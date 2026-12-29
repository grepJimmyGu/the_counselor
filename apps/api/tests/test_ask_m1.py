"""Slice M1 — Ask answers questions about reported figures and indicators.

`q1` (figures) is worked out on the server from the filings route's values;
`t1` (indicators) from the signal scan and `technical_read` on the stored
bars. The model only repeats; the number check counts the items it cites.
Every model is a fake; nothing reaches the network.

The q1 fixture, worked by hand (12 quarters of 91 days, Dec 31, 2023 to
Sep 30, 2026; free cash flow in $ billions):
    20 21 19 22 | 24 25 23 21 | 22 20 18 17
    a year earlier (from the 5th): +20.0% +19.0% +21.1% −4.5% −8.3% −20.0% −21.7% −19.0%
    fell against a year earlier 5 quarters in a row; 17 is the lowest of 12;
    four quarters to Sep 30, 2026: 22+20+18+17 = 77, a year earlier
    24+25+23+21 = 93, change 77/93 − 1 = −17.2%.
Operating margin (%): 40 41 42 43 | 44 45 44 45 | 46 47 46 45
    a year earlier (points): +4 +4 +2 +2 +2 +2 +2 0 → no run (the latest is level);
    45 is 4th highest of 12 (46, 47, 46 above it).
"""
from __future__ import annotations

import asyncio
import json
from datetime import date
from types import SimpleNamespace
from typing import List

import pytest
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker
from sqlalchemy.pool import StaticPool

from app.schemas.filing_analysis import FilingAnalysisResponse
from app.services.ask import check as checks
from app.services.ask import figures, indicators, retrieve, understand
from app.services.technical_read import technical_read
from tests.test_ask import HEADLINE, ask, db, given, scan, world  # noqa: F401 — fixtures

ENDS = ["2023-12-31", "2024-03-31", "2024-06-30", "2024-09-30", "2024-12-31", "2025-03-31", "2025-06-30",
        "2025-09-30", "2025-12-31", "2026-03-31", "2026-06-30", "2026-09-30"]
FCF = [20, 21, 19, 22, 24, 25, 23, 21, 22, 20, 18, 17]
MARGIN = [40, 41, 42, 43, 44, 45, 44, 45, 46, 47, 46, 45]


def msft(days=None, symbol="MSFT") -> FilingAnalysisResponse:
    days = days or [91] * 12
    quarters = [{"label": f"Q{(i + 2) % 4 + 1} FY{2024 + (i + 2) // 4}", "period_end": end, "form": "10-Q",
                 "filed": end[:8] + "28", "days": days[i],
                 "values": {"free_cash_flow": FCF[i] * 1e9, "operating_margin": MARGIN[i] / 100,
                            "revenue": (60 + i) * 1e9}}
                for i, end in enumerate(ENDS)]
    return FilingAnalysisResponse(
        symbol=symbol, company_name="Microsoft Corporation", cik="789019", latest=quarters[-1], quarters=quarters,
        metrics=[{"key": "free_cash_flow", "label": "Free cash flow", "group": "Cash", "unit": "usd",
                  "better": "up", "change_kind": "relative", "note": "Lowest of the last 12 quarters."}],
        findings=[], computed_at="2026-12-04T22:00:00+00:00",
    )


def block(shown, key):
    return next(f for f in shown["figures"] if f["key"] == key)


# ── q1: the figures, by hand ─────────────────────────────────────────────────


def test_free_cash_flow_by_hand():
    shown = figures.figures_shown(msft(), ["free_cash_flow"])
    fcf = block(shown, "free_cash_flow")
    assert fcf["unit"] == "usd_billions" and fcf["change_from_a_year_earlier_in"] == "percent"
    assert [r[2] for r in fcf["by_quarter"]] == [float(v) for v in FCF]
    assert [r[3] for r in fcf["by_quarter"]] == [None] * 4 + [20.0, 19.0, 21.1, -4.5, -8.3, -20.0, -21.7, -19.0]
    assert fcf["by_quarter"][-1][:2] == ["Q2 FY2027", "2026-09-30"]
    assert fcf["run_against_a_year_earlier"] == {"direction": "fell", "quarters_in_a_row": 5, "ending": "Q2 FY2027"}
    assert fcf["latest_rank"] == {"place": "lowest", "of_quarters": 12}
    assert fcf["trailing_four_quarters"] == {
        "four_quarters_to": "2026-09-30", "total": 77.0, "a_year_earlier_four_quarters_to": "2025-09-30",
        "a_year_earlier_total": 93.0, "change_pct": -17.2}
    assert fcf["note"] == "Lowest of the last 12 quarters."     # the route's own
    assert (shown["latest_filed"], shown["quarters_shown"]) == ("2026-09-28", 12)


def test_a_percentage_moves_in_points_and_is_not_summed():
    om = block(figures.figures_shown(msft(), ["operating_margin"]), "operating_margin")
    assert om["unit"] == "percent" and om["change_from_a_year_earlier_in"] == "percentage_points"
    assert [r[2] for r in om["by_quarter"]][-1] == 45.0
    assert [r[3] for r in om["by_quarter"]][4:] == [4.0, 4.0, 2.0, 2.0, 2.0, 2.0, 2.0, 0.0]
    assert "run_against_a_year_earlier" not in om          # level against a year earlier
    assert om["latest_rank"] == {"place": "4th highest", "of_quarters": 12}
    assert "trailing_four_quarters" not in om               # a margin does not add up


def test_no_metric_named_means_the_standard_four_and_a_missing_one_is_named():
    shown = figures.figures_shown(msft(), [])
    assert [f["key"] for f in shown["figures"]] == ["revenue", "operating_margin", "free_cash_flow"]
    assert shown["not_reported"] == ["Net cash (cash less debt)"]
    lacking = figures.figures_shown(msft(), ["deferred_revenue", "free_cash_flow"])
    assert lacking["not_reported"] == ["Deferred revenue"] and len(lacking["figures"]) == 1
    # Keys off the list are dropped; at most four.
    assert [f["key"] for f in figures.figures_shown(msft(), ["made_up", "free_cash_flow"])["figures"]] == [
        "free_cash_flow"]


def test_quarters_of_different_lengths_are_not_compared():
    """A 98-day quarter (a 14-week one) is not compared with a 91-day one a
    year earlier, its four-quarter total is not a year, and no rank is
    claimed while the quarters shown differ in length (the route's rule)."""
    days = [91] * 11 + [98]
    fcf = block(figures.figures_shown(msft(days), ["free_cash_flow"]), "free_cash_flow")
    assert fcf["by_quarter"][-1][3] is None
    assert "run_against_a_year_earlier" not in fcf          # the latest has no comparison, so no run
    assert isinstance(fcf["latest_rank"], str) and fcf["latest_rank"].startswith("not ranked")
    assert fcf["trailing_four_quarters"]["total"] == 77.0     # 91·3 + 98 = 371 days: still a year
    # A margin is not length-dependent: still compared and ranked.
    om = block(figures.figures_shown(msft(days), ["operating_margin"]), "operating_margin")
    assert om["by_quarter"][-1][3] == 0.0 and om["latest_rank"]["place"] == "4th highest"


# ── the understanding step ───────────────────────────────────────────────────


def test_is_msft_free_cash_flow_declining_is_understood_as_figures():
    """Fixture reply: what a model returns for the question is not tested
    here; that its reply picks the source and the key is."""
    assert "free_cash_flow (Free cash flow)" in understand.SYSTEM
    assert "is free cash flow declining: figures" in understand.SYSTEM
    got = understand.parse({"tickers": ["MSFT"], "sources": ["figures"], "metrics": ["free_cash_flow"]},
                           {"MSFT"})
    assert (got.tickers, got.sources, got.metrics) == (["MSFT"], ["figures"], ["free_cash_flow"])
    # Off-list keys go, at most four, duplicates once; a reply without metrics is fine.
    many = understand.parse({"tickers": [], "sources": [], "metrics": [
        "REVENUE", "revenue", "ebitda", "debt", "net_cash", "inventory", "receivables"]}, set())
    assert many.metrics == ["revenue", "debt", "net_cash", "inventory"]
    assert understand.parse({"tickers": [], "sources": []}, set()).metrics == []


def test_the_free_cash_flow_question_end_to_end(world):
    world.sources.filings["MSFT"] = msft()
    world.model.understood = {"tickers": ["MSFT"], "sources": ["figures"], "metrics": ["free_cash_flow"]}
    world.model.reply = {
        "headline": "Yes: MSFT's free cash flow fell against a year earlier for 5 quarters in a row.",
        "paragraph": ("Free cash flow was $17 billion in the quarter to Sep 30, 2026, down 19.0% from a year "
                      "earlier and the lowest of 12 quarters. Over four quarters it totalled $77 billion, "
                      "against $93 billion a year earlier, down 17.2%."),
        "used": ["q1"],
    }
    body = ask(world, "is MSFT free cash flow declining").json()
    assert body["status"] == "answered", body
    assert body["headline"].startswith("Yes: MSFT's free cash flow fell")
    assert list(given(world)) == ["q1"]                  # only the figures were fetched
    assert [f["key"] for f in given(world)["q1"]["figures"]] == ["free_cash_flow"]
    [q] = body["used"]
    assert (q["kind"], q["label"], q["date"]) == (
        "figures", "MSFT's reported figures, 12 quarters to Sep 30, 2026", "2026-09-28")
    assert "MSFT's reported figures, 12 quarters to Sep 30, 2026" in body["looked_at"]
    assert world.sources.calls == [("finding", "MSFT")]  # one filings fetch, no price read


def test_a_stock_with_no_filings_has_no_q1_and_says_why(world):
    world.model.understood = {"tickers": ["AAPL"], "sources": ["figures"], "metrics": []}
    body = ask(world, "how are AAPL's margins").json()
    assert body["status"] == "nothing_found"
    assert body["looked_at"] == ["AAPL's reported figures: no SEC filing data (funds and some companies file none)"]


def test_a_general_question_fetches_all_eight(world):
    world.sources.filings["AAPL"], world.sources.scans["AAPL"] = msft(symbol="AAPL"), scan()
    world.sources.closes["AAPL"] = [(d, 100.0 + i * 0.1) for i, d in enumerate(_weekdays(date(2026, 12, 4), 300))]
    world.model.understood = {"tickers": ["AAPL"], "sources": []}
    world.model.reply = {"paragraph": "The items do not say.", "used": []}
    ask(world, "anything new about Apple?")
    kinds = {i["kind"] for i in given(world).values()}
    assert kinds == {"news", "move", "closes", "sector", "finding", "scan", "figures", "indicators"}
    assert ("finding", "AAPL") in world.sources.calls and ("indicators", "AAPL") in world.sources.calls


# ── t1: the scan's and technical_read's own numbers ──────────────────────────


def _weekdays(end: date, n: int) -> List[date]:
    out, d = [], end
    while len(out) < n:
        if d.weekday() < 5:
            out.append(d)
        d = date.fromordinal(d.toordinal() - 1)
    return out[::-1]


@pytest.fixture
def stored(monkeypatch):
    """Eleven years of synthetic bars (the engine golden's), read through
    the real `_prices_sync`."""
    from app.db.migrations import run_startup_migrations
    from app.db.session import Base
    from app.api.routes import signal_scan as scan_route
    from tests import engine_golden_cases as golden

    engine = create_engine("sqlite://", connect_args={"check_same_thread": False}, poolclass=StaticPool, future=True)
    Base.metadata.create_all(engine)
    run_startup_migrations(engine)
    maker = sessionmaker(bind=engine, future=True)
    with maker() as s:
        golden.seed_bars(s)
    monkeypatch.setattr("app.db.session.SessionLocal", maker)
    scan_route._cache.clear()
    yield maker
    scan_route._cache.clear()
    engine.dispose()


def test_t1_is_the_scans_and_technical_reads_numbers(stored):
    from app.api.routes.signal_scan import cached_scan

    scan_answer, closes = retrieve._prices_sync("AAA")
    item = retrieve.indicators_item("AAA", closes, scan_answer)
    t1 = item.shown
    assert item.id == "t1" and item.kind == "indicators" and t1["as_of"] == "2026-12-24"
    # Every candidate the scan read, with the scan's value, side and share.
    with stored() as s:
        same = cached_scan(s, "AAA")
    assert [r["indicator"] for r in t1["indicators"]] == [r.label for r in same.every]
    assert len(same.every) >= 12
    for shown, r in zip(t1["indicators"], same.every):
        assert shown["value"] == round(r.value, 4) and shown["side_of_its_median"] == r.side
        assert shown["share_of_days_at_or_beyond"] == round(r.share_of_days, 4) and shown["sentence"] == r.sentence
    # The averages are technical_read's, on the same closes.
    read = technical_read(closes[-indicators.READ_SESSIONS:])
    price = closes[-1][1]
    for avg, sid in zip(t1["moving_averages"], ("trend20", "trend50", "trend200")):
        gap = read.signal(sid).number
        assert avg["close_above_or_below_pct"] == round(gap * 100, 2)
        assert avg["value"] == round(price / (1 + gap), 2)
    # And the scan's own distance from the 200-day average is the same fact.
    d200 = next(r for r in same.every if r.key == "distance_200")
    assert abs(d200.value - read.signal("trend200").number) < 1e-9
    # 52 weeks = technical_read's last 252 closes; returns from calendar months back.
    year = closes[-252:]
    assert t1["52_week_high_close"] == [max(year, key=lambda p: p[1])[0].isoformat(), round(max(c for _, c in year), 2)]
    assert t1["52_week_low_close"][1] == round(min(c for _, c in year), 2)
    by = {r["over"]: r for r in t1["returns"]}
    assert set(by) == {"1 month", "3 months", "6 months", "12 months", "year to date"}
    base = [c for d, c in closes if d <= date(2025, 12, 24)][-1]
    assert by["12 months"]["return_pct"] == round((price / base - 1) * 100, 2)
    assert by["year to date"]["from_close_on"] == "2025-12-31"


def test_t1_with_too_few_closes_is_absent():
    assert retrieve.indicators_item("ZZ", [(date(2026, 1, 1), 10.0)] * 10, None) is None


# ── the check ────────────────────────────────────────────────────────────────


def _q1_t1():
    q1 = retrieve.figures_item(msft(), ["free_cash_flow", "operating_margin"])
    closes = [(d, 100.0 + (i % 37) * 0.7) for i, d in enumerate(_weekdays(date(2026, 12, 4), 400))]
    t1 = retrieve.indicators_item("MSFT", closes, None)
    return q1, t1


def test_a_number_only_in_an_uncited_item_is_rejected():
    q1, t1 = _q1_t1()
    close = t1.shown["close"]
    reply = {"headline": "MSFT's free cash flow fell.", "paragraph": f"MSFT closed at ${close} on Dec 4.",
             "used": ["q1"]}
    verdict = checks.check(reply, [q1, t1])
    assert verdict.status == "rejected" and f"${close}" in verdict.reason
    assert checks.check({**reply, "used": ["t1"]}, [q1, t1]).status == "answered"


def test_the_headline_is_required_and_checked():
    q1, _ = _q1_t1()
    good = {"headline": "Free cash flow fell 19.0% from a year earlier.",
            "paragraph": "It was $17 billion in the quarter to Sep 30, 2026.", "used": ["q1"]}
    verdict = checks.check(good, [q1])
    assert (verdict.status, verdict.headline) == ("answered", good["headline"])
    assert checks.check({**good, "headline": "Free cash flow fell 31%."}, [q1]).reason == \
        "numbers not in the cited items: ['31%']"
    assert checks.check({k: v for k, v in good.items() if k != "headline"}, [q1]).reason == \
        "reply is not {headline, paragraph, used}"
    assert checks.check({**good, "headline": " "}, [q1]).reason == "empty headline"
    assert checks.check({**good, "headline": "You should buy it now."}, [q1]).status == "rejected"
    assert checks.check({**good, "paragraph": "word " * 150}, [q1]).reason.startswith("paragraph is ")


def test_the_instruction_asks_for_a_headline_and_70_words():
    from app.services.ask import prompt

    assert "at most 20 words" in prompt.SYSTEM and "at most 70 words" in prompt.SYSTEM
    assert "120 words" not in prompt.SYSTEM and "never calculate one yourself" in prompt.SYSTEM


def test_a_plain_number_no_longer_matches_a_share_times_100():
    """Changed in M1, on purpose: a plain "62" passed on a share of 0.62."""
    item = retrieve.Item(id="x1", kind="scan", label="x", date=None, shown={"share": 0.62, "move_pct": 1.25})
    assert checks.unsupported_numbers("It was 62% of days.", [item]) == []
    assert checks.unsupported_numbers("It was 62 days.", [item]) == ["62"]
    assert checks.unsupported_numbers("It moved 1.25%.", [item]) == []
    assert checks.unsupported_numbers("It cost $62.", [item]) == ["$62"]


def _passing(check_module, cited) -> tuple:
    plain = sum(1 for n in range(101) if not check_module.unsupported_numbers(f"It was {n} then.", cited))
    pct = sum(1 for n in range(101) if not check_module.unsupported_numbers(f"It was {n}% then.", cited))
    return plain, pct


# The integers 0–100 that pass, written plain ("It was 45 then.") and with %
# ("45%"), with each set of items cited at once. "main" is main (f585bdf)'s
# check.py loaded from git, run on the same items (x1 without the field M1
# added); "m1" is this check. The rule is stricter on every set; more true
# figures cited means more true numbers pass (the planner's reading of "not
# looser", 2026-12-28).
#   old: n1–n3, m1, c1, s1 from a real question, f1 and x1 from test_ask.py
#   q1:  the hand-worked MSFT fixture above (free cash flow, operating margin)
#   t1:  AAA on the engine golden's synthetic bars, 14 scan readings
COUNTS = {           # (main plain, main %), (m1 plain, m1 %)
    "old": ((39, 27), (22, 27)),
    "q1": ((34, 29), (28, 28)),
    "t1": ((41, 39), (38, 39)),
    "old+q1+t1": ((59, 58), (55, 58)),
}


def test_the_number_check_is_not_looser(world, stored):
    from tests.test_ask import filing

    world.sources.filings["AAPL"], world.sources.scans["AAPL"] = filing(), scan()
    world.model.reply = {"paragraph": "The items do not say.", "used": []}
    ask(world, "What's going on with AAPL?")
    old = [retrieve.Item(id=k, kind=v["kind"], label="", date=None, shown=v) for k, v in given(world).items()
           if k != "q1"]
    q1, _ = _q1_t1()
    scan_answer, closes = retrieve._prices_sync("AAA")
    t1 = retrieve.indicators_item("AAA", closes, scan_answer)
    assert len(t1.shown["indicators"]) == 14
    got = {"old": _passing(checks, old), "q1": _passing(checks, [q1]), "t1": _passing(checks, [t1]),
           "old+q1+t1": _passing(checks, old + [q1, t1])}
    for name, (before, after) in COUNTS.items():
        assert got[name] == after, (name, got[name])
        assert after[0] <= before[0] and after[1] <= before[1], name
