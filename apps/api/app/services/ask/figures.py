"""Slice M1: `q1`, a company's reported figures, worked out on the server.

The model may only repeat numbers that are in an item (`check.py`), so every
figure a question about reported numbers needs is computed here, from the
filings route's own values (`FilingAnalysisResponse`): no second source and
no second definition.

For each metric asked about (at most four keys of `filing_financials.METRICS`,
or the standard four):

- the figure each quarter shown, oldest first, with its change from the same
  quarter a year earlier (four quarters back, as the route compares), in the
  metric's own kind of change: percent for amounts, points for percentages,
  plain difference for ratios, days and net cash;
- for flow amounts (dollars that add up over a quarter), the trailing
  four-quarter total, latest and a year earlier, and the change;
- how many quarters in a row it fell (or rose) against a year earlier;
- where the latest sits among the quarters shown;
- the route's own note on the metric, when it has one.

Flow figures are never compared across quarters of different lengths (the
route's rule, `comparable_lengths`), and highs, lows and ranks are not
claimed when the quarters shown differ in length.

Amounts are sent in billions or millions with two decimals and the unit
named, percentages as percentages: the model writes "$25.41 billion" or
"45.2%" and the number check finds the same figure.
"""
from __future__ import annotations

from typing import Any, Dict, List, Optional, Sequence, Tuple

from app.services.filing_financials import LENGTH_DEPENDENT, METRICS, comparable_lengths

DEFAULT_KEYS = ("revenue", "operating_margin", "free_cash_flow", "net_cash")
MAX_KEYS = 4
LABELS: Dict[str, str] = {key: label for key, label, *_ in METRICS}
UNITS: Dict[str, str] = {key: unit for key, _, _, unit, _ in METRICS}
# Four quarters that make a year: 52 or 53 weeks, with room for a calendar quarter's 90–92 days.
YEAR_DAYS = (350, 380)
# Changes and gaps smaller than this are float noise (0.45 - 0.45), not a move.
EPS = 1e-9


def change_kind(key: str) -> str:
    """The route's rule (`build_metrics`): points for percentages, a plain
    difference for ratios, days and net cash (it crosses zero), otherwise a
    relative change."""
    unit = UNITS[key]
    if key == "net_cash":
        return "absolute"
    return {"percent": "points", "ratio": "absolute", "days": "absolute"}.get(unit, "relative")


def is_flow(key: str) -> bool:
    return key in LENGTH_DEPENDENT and UNITS[key] == "usd"


def _change(now: Optional[float], then: Optional[float], kind: str) -> Optional[float]:
    if now is None or then is None:
        return None
    if kind == "relative":
        return now / then - 1 if then > 0 else None
    return now - then


def _scale(key: str, values: Sequence[Optional[float]]) -> Tuple[str, float, int]:
    """(unit named to the model, divisor, decimals)."""
    unit = UNITS[key]
    if unit in ("usd", "shares"):
        biggest = max((abs(v) for v in values if v is not None), default=0.0)
        word = "usd" if unit == "usd" else "shares"
        return (f"{word}_billions", 1e9, 2) if biggest >= 1e9 else (f"{word}_millions", 1e6, 2)
    if unit == "percent":
        return "percent", 0.01, 2
    if unit == "per_share":
        return "usd_per_share", 1.0, 2
    if unit == "days":
        return "days", 1.0, 1
    return "ratio", 1.0, 2


def _shown_change(value: Optional[float], kind: str, divisor: float, decimals: int) -> Optional[float]:
    if value is None:
        return None
    if kind == "relative":
        return round(value * 100, 1)          # percent
    if kind == "points":
        return round(value * 100, 1)          # percentage points
    return round(value / divisor, decimals)   # in the figure's own unit


def _ordinal(n: int) -> str:
    suffix = "th" if 10 <= n % 100 <= 20 else {1: "st", 2: "nd", 3: "rd"}.get(n % 10, "th")
    return f"{n}{suffix}"


def metric_figures(key: str, quarters: Sequence[Any], note: Optional[str]) -> Optional[Dict[str, Any]]:
    """One metric's block, or None when no quarter shown reports it."""
    values = [q.values.get(key) for q in quarters]
    if all(v is None for v in values):
        return None
    kind = change_kind(key)
    flow = key in LENGTH_DEPENDENT
    unit, divisor, decimals = _scale(key, values)

    def same_length(a: Any, b: Any) -> bool:
        return not flow or (a.days is not None and b.days is not None and comparable_lengths(a.days, b.days))

    yoy: List[Optional[float]] = []
    rows = []
    for i, (q, v) in enumerate(zip(quarters, values)):
        change = None
        if i >= 4 and same_length(q, quarters[i - 4]):
            change = _change(v, values[i - 4], kind)
        yoy.append(change)
        rows.append([q.label, q.period_end, None if v is None else round(v / divisor, decimals),
                     _shown_change(change, kind, divisor, decimals)])

    block: Dict[str, Any] = {
        "metric": LABELS[key], "key": key, "unit": unit,
        "change_from_a_year_earlier_in": {"relative": "percent", "points": "percentage_points",
                                          "absolute": unit}[kind],
        "by_quarter_columns": ["quarter", "period_end", "value", "change_from_a_year_earlier"],
        "by_quarter": rows,
    }

    # Run: quarters in a row, ending with the latest, below (or above) a year earlier.
    run, direction = 0, 0
    for change in reversed(yoy):
        if change is None or abs(change) < EPS:
            break
        step = 1 if change > 0 else -1
        if direction and step != direction:
            break
        direction, run = step, run + 1
    if run:
        block["run_against_a_year_earlier"] = {"direction": "rose" if direction > 0 else "fell",
                                               "quarters_in_a_row": run, "ending": quarters[-1].label}

    # Where the latest sits among the quarters shown.
    known = [v for v in values if v is not None]
    latest = values[-1]
    mixed = flow and len({round((q.days or 0) / 7) for q in quarters}) > 1
    if latest is not None and len(known) >= 2:
        if mixed:
            block["latest_rank"] = ("not ranked: the quarters shown differ in length, so a longer one "
                                    "would rank higher by its length")
        else:
            higher = sum(1 for v in known if v > latest + EPS)
            lower = sum(1 for v in known if v < latest - EPS)
            if higher == 0:
                place = "highest"
            elif lower == 0:
                place = "lowest"
            else:
                place = f"{_ordinal(higher + 1)} highest"
            block["latest_rank"] = {"place": place, "of_quarters": len(known)}

    if is_flow(key):
        block["trailing_four_quarters"] = _trailing(quarters, values, divisor, decimals)
    if note:
        block["note"] = note
    return block


def _trailing(quarters: Sequence[Any], values: Sequence[Optional[float]], divisor: float,
              decimals: int) -> Optional[Dict[str, Any]]:
    """The sum of the last four quarters and of the four before them, each
    only when all four are reported and together make a year."""
    def total(end: int) -> Optional[Tuple[float, Any]]:
        start = end - 3
        if start < 0:
            return None
        window = list(range(start, end + 1))
        if any(values[i] is None for i in window):
            return None
        days = [quarters[i].days for i in window]
        if any(d is None for d in days) or not (YEAR_DAYS[0] <= sum(days) <= YEAR_DAYS[1]):
            return None
        return sum(values[i] for i in window), quarters[end]

    last = len(values) - 1
    now, then = total(last), total(last - 4)
    if now is None:
        return None
    out: Dict[str, Any] = {"four_quarters_to": now[1].period_end, "total": round(now[0] / divisor, decimals)}
    if then is not None:
        out["a_year_earlier_four_quarters_to"] = then[1].period_end
        out["a_year_earlier_total"] = round(then[0] / divisor, decimals)
        change = _change(now[0], then[0], "relative")
        if change is not None:
            out["change_pct"] = round(change * 100, 1)
    return out


def figures_shown(analysis: Any, keys: Sequence[str]) -> Dict[str, Any]:
    """The item's fields, from the filings route's answer."""
    keys = [k for k in dict.fromkeys(keys) if k in LABELS][:MAX_KEYS] or list(DEFAULT_KEYS)
    notes = {m.key: m.note for m in analysis.metrics}
    latest = analysis.latest
    shown: Dict[str, Any] = {
        "id": "q1", "kind": "figures", "symbol": analysis.symbol, "company": analysis.company_name,
        "source": "SEC filings (10-Q and 10-K)", "latest_quarter": latest.label,
        "latest_period_end": latest.period_end, "latest_form": latest.form or "", "latest_filed": latest.filed or "",
        "quarters_shown": len(analysis.quarters), "figures": [],
    }
    missing = []
    for key in keys:
        block = metric_figures(key, analysis.quarters, notes.get(key))
        if block is None:
            missing.append(LABELS[key])
        else:
            shown["figures"].append(block)
    if missing:
        shown["not_reported"] = missing
    return shown
