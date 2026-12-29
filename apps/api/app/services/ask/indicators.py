"""Slice M1: `t1`, a stock's price, trend and indicators as of its last
stored close, for a question about any of them (not only what is unusual).

Every number comes from the code that already computes it:

- every indicator the signal scan reads (`SignalScanResponse.every`, the
  route's cached answer): its value, which side of its own median it is on,
  the share of days in the stock's history at or beyond it, and the scan's
  own sentence;
- the 20-, 50- and 200-day averages and the close's distance from each:
  `technical_read` (the app's arithmetic), on the same adjusted closes the
  scan reads. The average is the close divided by one plus that distance;
- the 52-week high and low: the highest and lowest of the last 252 closes,
  as `technical_read` takes them, with the day each was set;
- returns: the last close against the last close on or before the same day
  1, 3, 6 and 12 calendar months earlier, and against the last close of the
  year before (year to date).

Percentages are sent as percentages (2 decimals) and prices in dollars.
"""
from __future__ import annotations

from datetime import date
from typing import Any, Dict, List, Optional, Sequence, Tuple

from app.services.technical_read import TRADING_DAYS_PER_YEAR, technical_read

RETURN_MONTHS = (1, 3, 6, 12)
AVERAGES = (("trend20", 20), ("trend50", 50), ("trend200", 200))
# technical_read's RSI is seeded from the first closes it is given; the app
# reads six years. Only its averages are used here, which do not depend on it.
READ_SESSIONS = 6 * TRADING_DAYS_PER_YEAR


def months_before(day: date, months: int) -> date:
    index = day.year * 12 + day.month - 1 - months
    year, month = divmod(index, 12)
    for d in (day.day, 30, 29, 28):
        try:
            return date(year, month + 1, d)
        except ValueError:
            continue
    raise ValueError(day)


def _pct(value: Optional[float]) -> Optional[float]:
    return None if value is None else round(value * 100, 2)


def _close_on_or_before(closes: Sequence[Tuple[date, float]], day: date) -> Optional[Tuple[date, float]]:
    found = None
    for d, c in closes:
        if d > day:
            break
        found = (d, c)
    return found


def indicators_shown(symbol: str, closes: Sequence[Tuple[date, float]], scan: Any) -> Optional[Dict[str, Any]]:
    """The item's fields, or None with fewer than 50 closes (technical_read's
    floor). `closes` are (date, adjusted close), oldest first; `scan` is the
    signal-scan route's answer for the same stored bars, or None."""
    closes = [(d, c) for d, c in closes if c > 0]
    read = technical_read(closes[-READ_SESSIONS:])
    if read is None:
        return None
    last_day, price = closes[-1]
    shown: Dict[str, Any] = {
        "id": "t1", "kind": "indicators", "symbol": symbol, "as_of": last_day.isoformat(),
        "close": round(price, 2), "history_start": closes[0][0].isoformat(),
    }

    year = closes[-TRADING_DAYS_PER_YEAR:]
    high = max(year, key=lambda p: p[1])
    low = min(year, key=lambda p: p[1])
    shown["52_week_high_close"] = [high[0].isoformat(), round(high[1], 2)]
    shown["52_week_low_close"] = [low[0].isoformat(), round(low[1], 2)]
    shown["52_week_sessions"] = len(year)

    returns: List[Dict[str, Any]] = []
    for months in RETURN_MONTHS:
        base = _close_on_or_before(closes, months_before(last_day, months))
        if base is not None and base[0] < last_day:
            returns.append({"over": f"{months} {'month' if months == 1 else 'months'}",
                            "from_close_on": base[0].isoformat(), "return_pct": _pct(price / base[1] - 1)})
    year_end = _close_on_or_before(closes, date(last_day.year - 1, 12, 31))
    if year_end is not None:
        returns.append({"over": "year to date", "from_close_on": year_end[0].isoformat(),
                        "return_pct": _pct(price / year_end[1] - 1)})
    shown["returns"] = returns

    averages = []
    for signal_id, window in AVERAGES:
        sig = read.signal(signal_id)
        if sig is None:
            continue
        averages.append({"average": f"{window}-day", "value": round(price / (1 + sig.number), 2),
                         "close_above_or_below_pct": _pct(sig.number)})
    shown["moving_averages"] = averages

    if scan is not None and getattr(scan, "status", None) == "ok":
        shown["indicators_as_of"] = scan.as_of.isoformat() if scan.as_of else ""
        shown["indicators"] = [
            {"indicator": r.label, "value": round(r.value, 4), "side_of_its_median": r.side,
             "share_of_days_at_or_beyond": round(r.share_of_days, 4), "days_in_history": r.days,
             "sentence": r.sentence, **({"not_counted": r.ignored} if r.ignored else {})}
            for r in scan.every
        ]
    elif scan is not None and getattr(scan, "message", None):
        shown["indicators_unavailable"] = scan.message
    return shown
