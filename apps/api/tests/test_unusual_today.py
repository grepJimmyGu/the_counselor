"""Slice L2 — "unusual today": the nightly job, its rows, and the read route.

The SEC call, the scan and the bar top-up are replaced by fakes that return
the two routes' own response types; nothing reaches the network. One test
runs the real scan path (`_scan_sync` through the route's cache) on the test
database.
"""
from __future__ import annotations

import asyncio
import logging
import time
from datetime import date, datetime, timedelta, timezone
from types import SimpleNamespace
from typing import Dict, List, Optional

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine, text
from sqlalchemy.orm import Session, sessionmaker
from sqlalchemy.pool import StaticPool

from app.api.routes import unusual_today as route
from app.db.migrations import run_startup_migrations
from app.db.session import Base
from app.jobs import unusual_today_job as job
from app.main import app
from app.models.unusual_check import UnusualCheck
from app.schemas.filing_analysis import FilingAnalysisResponse
from app.schemas.signal_scan import SignalScanResponse
from app.services import unusual_today as svc

# Thu 2026-12-24 (an early close) at 18:45 New York = 23:45 UTC.
EVENING = datetime(2026, 12, 24, 23, 45, tzinfo=timezone.utc)
SESSION = date(2026, 12, 24)
REAL_SCAN_SYNC = svc._scan_sync
BEFORE = date(2026, 12, 23)


def filing(symbol: str, lead: bool, filed: Optional[str] = "2026-11-19") -> FilingAnalysisResponse:
    q = {"label": "Q3 FY2027", "period_end": "2026-10-26", "form": "10-Q", "filed": filed,
         "filing_url": "https://www.sec.gov/x", "values": {"gross_margin": 0.55}}
    unusual = {"key": "gross_margin", "label": "Gross margin", "unit": "percent", "value": 0.55,
               "compared_with": "the same quarter a year earlier", "compared_value": 0.7,
               "compared_period_end": "2025-10-26", "gap": "down 15.0 points from a year earlier", "score": 3.0,
               "quarter_label": "Q3 FY2027", "period_end": "2026-10-26", "sentence": "Gross margin was 55.0%."}
    return FilingAnalysisResponse(
        symbol=symbol, company_name=symbol, cik="1", latest=q, quarters=[q], metrics=[], findings=[],
        lead=unusual if lead else None, nothing_unusual=None if lead else "Nothing is far from the last eight.",
        computed_at="2026-12-24T23:45:00+00:00")


def scan(symbol: str, unusual: bool, as_of: date = SESSION, status: str = "ok") -> SignalScanResponse:
    reading = {"key": "rsi_14", "label": "RSI (14 days)", "value": 21.4, "as_of": as_of.isoformat(), "side": "low",
               "share_of_days": 0.03, "days": 2500, "earlier_runs": 7, "recent_runs": [], "record_value": 12.9,
               "record_date": "2020-03-16", "history_start": "2016-12-05", "unusual": True,
               "sentence": "RSI (14 days) is 21.4."}
    return SignalScanResponse(
        symbol=symbol, status=status, as_of=as_of if status == "ok" else None,
        items=[reading] if unusual else [],
        nothing_unusual=None if unusual else "Nothing in its trend or indicators was unusual.", thresholds={})


@pytest.fixture
def world(monkeypatch):
    engine = create_engine("sqlite://", connect_args={"check_same_thread": False}, poolclass=StaticPool, future=True)
    Base.metadata.create_all(bind=engine)
    run_startup_migrations(engine)
    maker = sessionmaker(bind=engine, autoflush=False, autocommit=False, future=True)
    monkeypatch.setattr(svc, "_session_local", lambda: maker)

    w = SimpleNamespace(maker=maker, findings={}, scans={}, failing=set(), calls=[], top_ups=[], delay=0.0,
                        sec_down=set())

    async def finding(symbol):
        w.calls.append(("finding", symbol))
        if w.delay:
            await asyncio.sleep(w.delay)
        if symbol in w.failing:
            raise RuntimeError("broken")
        if symbol in w.sec_down:
            return None, svc.SEC_UNREACHABLE, False
        f = w.findings.get(symbol)
        return (f, None, True) if f is not None else (None, svc.NO_SEC_DATA, True)

    def scan_sync(symbol):
        w.calls.append(("scan", symbol))
        return w.scans.get(symbol) or scan(symbol, False, status="too_little_history")

    async def top_up(symbol, session):
        w.top_ups.append(symbol)
        return True

    monkeypatch.setattr(svc, "_finding", finding)
    monkeypatch.setattr(svc, "_scan_sync", scan_sync)
    monkeypatch.setattr(svc, "_top_up", top_up)
    monkeypatch.setattr(route, "_now", lambda: EVENING)
    from app.api.deps import _LEGACY_USER_ID, get_current_user_or_anonymous
    from app.db.session import get_db

    # Signed out by default; the `signed_in` fixture below signs in.
    app.dependency_overrides[get_db] = lambda: maker()
    app.dependency_overrides[get_current_user_or_anonymous] = lambda: SimpleNamespace(id=_LEGACY_USER_ID)
    w.client = TestClient(app)
    yield w
    app.dependency_overrides.pop(get_db, None)
    app.dependency_overrides.pop(get_current_user_or_anonymous, None)
    engine.dispose()


def rows(w) -> List[UnusualCheck]:
    with w.maker() as db:
        return db.query(UnusualCheck).order_by(UnusualCheck.symbol).all()


def run(symbols=None, now=EVENING):
    return asyncio.run(job.run(now, symbols))


# ── which symbols ────────────────────────────────────────────────────────────


def test_the_job_checks_what_the_server_keeps_per_user_plus_the_samples(world):
    with world.maker() as db:
        for sql in (
            "INSERT INTO trade_plans (id, user_id, symbol, instrument, entry, give_up, target, horizon, "
            "price_at_save, state, fired, created_at, updated_at) VALUES "
            "('t1','u1','crm','shares',1,1,1,'short',1,'watching','{}','2026-12-01','2026-12-01'),"
            "('t2','u1','IBM','shares',1,1,1,'short',1,'closed','{}','2026-12-01','2026-12-01')",
            "INSERT INTO paper_bots (id, user_id, symbol, rule, starting_cash, status, created_at, first_session) "
            "VALUES ('b1','u1','KO','{}',1,'running','2026-12-01','2026-12-01'),"
            "('b2','u1','PEP','{}',1,'stopped','2026-12-01','2026-12-01')",
            "INSERT INTO user_watchlists (user_id, symbol) VALUES ('u2','SHOP'), ('u3','000001.SZ')",
            "INSERT INTO option_plans (id, user_id, symbol, strategy, legs, underlying_price, as_of, created_at) "
            "VALUES ('o1','u1','AMD','long_call','[]',1,'2026-12-20','2026-12-20'),"
            "('o2','u1','INTC','long_call','[]',1,'2026-09-01','2026-09-01')",
        ):
            db.execute(text(sql))
        db.commit()
    found = svc.followed_symbols(SESSION)
    assert found["trade_plans"] == ["CRM"]          # closed plans are not followed
    assert found["paper_bots"] == ["KO"]            # stopped bots are not
    assert found["user_watchlists"] == ["SHOP"]     # a CN code is not a US ticker
    assert found["option_plans"] == ["AMD"]         # older than 60 days is not
    symbols = svc.symbols_to_check(SESSION)
    assert {"CRM", "KO", "SHOP", "AMD"} <= set(symbols)
    assert set(svc.SAMPLE_SYMBOLS) <= set(symbols) and len(svc.SAMPLE_SYMBOLS) == 20
    assert "IBM" not in symbols and "PEP" not in symbols and "INTC" not in symbols


def test_the_agent_profiles_frozen_watchlist_is_a_source(world):
    """`agent_profiles.watchlist` is what the phone last sent from the Agent
    screen (unreachable since #414): real symbols, frozen. Read as one more
    source."""
    from app.models.agent import AgentProfile

    with world.maker() as db:
        db.add(AgentProfile(user_id="u1", watchlist=["snow", "NVDA"]))
        db.add(AgentProfile(user_id="u2", watchlist=[]))
        db.commit()
    assert svc.followed_symbols(SESSION)["agent_profiles"] == ["NVDA", "SNOW"]


def test_a_missing_table_costs_that_source_only(world, monkeypatch):
    monkeypatch.setitem(svc._SOURCES, "nope", "SELECT symbol FROM no_such_table")
    found = svc.followed_symbols(SESSION)
    assert "nope" not in found and "trade_plans" in found


# ── the job ──────────────────────────────────────────────────────────────────


def test_one_row_per_symbol_and_session_with_both_route_answers(world, caplog):
    world.findings["NVDA"], world.scans["NVDA"] = filing("NVDA", True), scan("NVDA", False)
    world.findings["CRM"], world.scans["CRM"] = filing("CRM", False), scan("CRM", True)
    with caplog.at_level(logging.WARNING, logger="livermore.unusual_today"):
        totals = run(["NVDA", "CRM", "ZZZ"])
    assert (totals["done"], totals["failed"], totals["rows"]) == (3, 0, 3)
    crm, nvda, zzz = rows(world)
    assert (nvda.session_date, nvda.origin, nvda.complete) == (SESSION, "nightly", True)
    assert (nvda.finding_unusual, nvda.scan_unusual, nvda.scan_as_of) == (True, False, SESSION)
    assert nvda.finding == filing("NVDA", True).model_dump(mode="json")
    assert nvda.scan == scan("NVDA", False).model_dump(mode="json")
    assert (crm.finding_unusual, crm.scan_unusual) == (False, True)
    # No filings page and too little history: a row that says so.
    assert (zzz.finding, zzz.finding_note, zzz.finding_unusual, zzz.scan_unusual, zzz.complete) == (
        None, svc.NO_SEC_DATA, None, None, True)
    assert world.top_ups == ["NVDA", "CRM", "ZZZ"]
    [line] = [r.getMessage() for r in caplog.records if r.getMessage().startswith("unusual today for")]
    assert "3 symbols, 3 done, 0 already complete, 0 failed, 3 rows written" in line
    assert "s a symbol" in line and "3 topped up from the provider" in line


def test_a_second_run_skips_complete_rows_and_writes_nothing(world):
    world.scans["NVDA"] = scan("NVDA", False)
    run(["NVDA"])
    world.calls.clear()
    totals = run(["NVDA"])
    assert (totals["skipped"], totals["done"], totals["rows"]) == (1, 0, 0)
    assert world.calls == [] and len(rows(world)) == 1


def test_a_failed_symbol_never_stops_the_run(world, caplog):
    world.failing.add("BAD")
    with caplog.at_level(logging.WARNING, logger="livermore.unusual_today"):
        totals = run(["AAA", "BAD", "CCC", "DDD"])
    assert (totals["done"], totals["failed"]) == (3, 1)
    assert [r.symbol for r in rows(world)] == ["AAA", "CCC", "DDD"]
    assert any("BAD failed (RuntimeError: broken)" in r.getMessage() for r in caplog.records)


def test_an_incomplete_row_is_replaced_and_a_complete_one_never(world):
    # The bar for the session is not stored yet: the scan is of the day before.
    world.scans["NVDA"] = scan("NVDA", False, as_of=BEFORE)
    run(["NVDA"])
    [row] = rows(world)
    assert (row.complete, row.scan_as_of) == (False, BEFORE)
    world.scans["NVDA"] = scan("NVDA", True, as_of=SESSION)
    run(["NVDA"])
    [row] = rows(world)
    assert (row.complete, row.scan_as_of, row.scan_unusual) == (True, SESSION, True)
    # A late, stale computation cannot overwrite the complete row.
    stale = asyncio.run(svc.compute("NVDA", SESSION, top_up=False))
    stale.complete, stale.scan_as_of = False, BEFORE
    with world.maker() as db:
        assert svc.write(db, stale, "on_demand") is False
    assert rows(world)[0].scan_as_of == SESSION


def test_an_unreachable_sec_leaves_the_row_open_for_the_next_run(world):
    world.sec_down.add("NVDA")
    world.scans["NVDA"] = scan("NVDA", False)
    run(["NVDA"])
    assert rows(world)[0].complete is False and rows(world)[0].finding_note == svc.SEC_UNREACHABLE
    world.sec_down.clear()
    world.findings["NVDA"] = filing("NVDA", True)
    run(["NVDA"])
    assert rows(world)[0].complete is True and rows(world)[0].finding_unusual is True


def test_two_runs_at_once_write_one_row(world):
    world.scans["NVDA"] = scan("NVDA", False)
    world.delay = 0.05

    async def both():
        return await asyncio.gather(job.run(EVENING, ["NVDA"]), job.run(EVENING, ["NVDA"]))

    first, second = asyncio.run(both())
    assert len(rows(world)) == 1
    assert first["rows"] + second["rows"] >= 1


def test_a_closed_day_names_the_session_before_and_does_nothing_new(world):
    world.scans["NVDA"] = scan("NVDA", False)
    run(["NVDA"])  # Thursday Dec 24 (an early close: the 18:45 run is after it)
    world.calls.clear()
    # Friday Dec 25 is Christmas: the last completed session is still Dec 24.
    totals = run(["NVDA"], now=datetime(2026, 12, 25, 23, 45, tzinfo=timezone.utc))
    assert (totals["skipped"], totals["done"]) == (1, 0) and world.calls == []
    assert [r.session_date for r in rows(world)] == [SESSION]


def test_rows_older_than_ten_days_are_deleted(world):
    with world.maker() as db:
        for day in (SESSION - timedelta(days=11), SESSION - timedelta(days=10)):
            db.add(UnusualCheck(symbol="OLD", session_date=day, origin="nightly", complete=True))
        db.commit()
    totals = run([])
    assert totals["pruned"] == 1
    assert [r.session_date for r in rows(world)] == [SESSION - timedelta(days=10)]


def test_the_scheduler_entry_point_is_sync_and_never_raises(monkeypatch):
    async def boom(now=None, symbols=None):
        raise RuntimeError("x")

    monkeypatch.setattr(job, "run", boom)
    assert job.check_unusual_today()["done"] == 0


def test_the_late_evening_run_does_only_what_the_first_left_incomplete(world):
    world.scans["NVDA"] = scan("NVDA", False)
    world.scans["MSFT"] = scan("MSFT", False, as_of=BEFORE)   # its close bar was late
    run(["NVDA", "MSFT"])
    world.calls.clear()
    world.scans["MSFT"] = scan("MSFT", False)
    totals = run(["NVDA", "MSFT"], now=datetime(2026, 12, 25, 2, 45, tzinfo=timezone.utc))  # 21:45 Dec 24
    assert (totals["skipped"], totals["done"]) == (1, 1)
    assert {c[1] for c in world.calls} == {"MSFT"}
    assert all(r.complete for r in rows(world))


def test_the_schedule_is_after_the_paper_bot_judgement():
    from app.jobs.paper_bot_job import PAPER_BOT_SCHEDULE

    evening = dict((i, (h, m)) for i, _, h, m in job.UNUSUAL_TODAY_SCHEDULE)["unusual_today_evening"]
    bots = dict((i, (h, m)) for i, _, h, m in PAPER_BOT_SCHEDULE)["paper_bots_evening"]
    assert evening > bots == (18, 30)
    times = {(d, h, m) for _, d, h, m in job.UNUSUAL_TODAY_SCHEDULE}
    assert times == {("mon-fri", 18, 45), ("mon-fri", 21, 45), ("tue-sat", 8, 15)}


# ── the read route ───────────────────────────────────────────────────────────


def ask(w, symbols, **extra):
    return w.client.post("/api/unusual-today", json={"symbols": symbols, **extra})


@pytest.fixture
def signed_in(world):
    from app.api.deps import get_current_user_or_anonymous

    app.dependency_overrides[get_current_user_or_anonymous] = lambda: SimpleNamespace(id="user-1")
    yield world


def test_signed_out_only_stored_rows_are_served(world):
    """Nobody signed out can make the server compute rows: a stock with no
    row says it is checked after the close, and nothing is computed or
    stored."""
    world.scans["NVDA"] = scan("NVDA", False)
    run(["NVDA"])
    world.calls.clear()
    nvda, ibm = ask(world, ["NVDA", "IBM"]).json()["rows"]
    assert nvda["status"] == "checked"
    assert (ibm["status"], ibm["message"]) == ("not_checked", "Checked after today's close.")
    assert world.calls == [] and [r.symbol for r in rows(world)] == ["NVDA"]


def test_stored_rows_come_back_with_the_marks_facts(world):
    world.findings["NVDA"], world.scans["NVDA"] = filing("NVDA", True), scan("NVDA", True)
    world.scans["MSFT"] = scan("MSFT", False)
    run(["NVDA", "MSFT"])
    world.calls.clear()
    body = ask(world, ["nvda", "MSFT"]).json()
    assert body["session_date"] == "2026-12-24" and (body["checked"], body["unusual"]) == (2, 1)
    nvda, msft = body["rows"]
    assert (nvda["status"], nvda["unusual"], nvda["finding_label"], nvda["scan_labels"]) == (
        "checked", True, "Gross margin", ["RSI (14 days)"])
    assert nvda["finding"] is None and nvda["scan"] is None   # marks only
    assert (msft["unusual"], msft["finding_unusual"], msft["finding_note"]) == (False, None, svc.NO_SEC_DATA)
    assert world.calls == []  # served from the rows: neither route was called


def test_detail_carries_the_two_route_answers_whole(world):
    world.findings["NVDA"], world.scans["NVDA"] = filing("NVDA", True), scan("NVDA", True)
    run(["NVDA"])
    row = ask(world, ["NVDA"], detail=True).json()["rows"][0]
    assert FilingAnalysisResponse(**row["finding"]) == filing("NVDA", True)
    assert SignalScanResponse(**row["scan"]) == scan("NVDA", True)


def test_a_row_from_the_session_before_is_served_with_its_date(world):
    world.scans["NVDA"] = scan("NVDA", False, as_of=BEFORE)
    run(["NVDA"], now=datetime(2026, 12, 23, 23, 45, tzinfo=timezone.utc))
    world.calls.clear()
    row = ask(world, ["NVDA"]).json()["rows"][0]
    assert (row["status"], row["session_date"]) == ("checked", "2026-12-23")
    assert world.calls == []


def test_a_stock_nobody_follows_is_computed_when_first_asked_and_kept(signed_in):
    signed_in.scans["IBM"] = scan("IBM", True)
    body = ask(signed_in, ["IBM"]).json()
    assert body["rows"][0]["status"] == "checked" and body["rows"][0]["unusual"] is True
    [row] = rows(signed_in)
    assert (row.symbol, row.origin, row.session_date) == ("IBM", "on_demand", SESSION)
    assert signed_in.top_ups == []      # the route makes no provider call
    signed_in.calls.clear()
    ask(signed_in, ["IBM"])
    assert signed_in.calls == []        # kept for the session


def test_what_is_not_done_in_time_says_checked_after_the_close(signed_in, monkeypatch):
    """The answer does not wait past the budget. (The unfinished computation
    goes on and is stored on a running server; a TestClient ends its loop
    with the request, so that part is not shown here.)"""
    monkeypatch.setattr(route, "ON_DEMAND_SECONDS", 0.05)
    signed_in.delay = 0.3
    started = time.perf_counter()
    row = ask(signed_in, ["IBM"]).json()["rows"][0]
    assert time.perf_counter() - started < 0.3
    assert (row["status"], row["message"]) == ("not_checked", "Checked after today's close.")


def test_a_stock_livermore_does_not_cover_is_said_plainly(world):
    row = ask(world, ["ZZZZZ"]).json()["rows"][0]
    assert (row["status"], row["message"]) == ("not_checked", "Livermore doesn't check this stock.")
    assert world.calls == [] and rows(world) == []


def test_at_most_ten_are_computed_a_request(signed_in):
    from app.data.sp500_tickers import SP500_TICKERS

    symbols = [s for s in SP500_TICKERS if "." not in s][:14]
    body = ask(signed_in, symbols).json()
    assert body["checked"] == 10
    assert [r["status"] for r in body["rows"]].count("not_checked") == 4


def test_a_malformed_body_is_422(world):
    """Changed in review: an entry that is not a US ticker used to make the
    whole list a 422. It is now a "not_checked" row (see the test below);
    only a malformed body is a 422."""
    assert ask(world, []).status_code == 422
    assert ask(world, ["AAPL"] * 61).status_code == 422
    assert world.client.post("/api/unusual-today", json={"symbols": "AAPL"}).status_code == 422


def test_an_identifier_that_is_not_a_ticker_does_not_fail_the_list(world):
    """A brokerage holding can be a fund or bond identifier (nine characters,
    digits and letters; this one is made up). It gets its own row and the
    rest of the list is answered."""
    world.scans["NVDA"] = scan("NVDA", True)
    run(["NVDA"])
    body = ask(world, ["NVDA", "Q1W2E3R4T", "NOT A TICKER"])
    assert body.status_code == 200
    nvda, odd, spaced = body.json()["rows"]
    assert (nvda["status"], nvda["unusual"]) == ("checked", True)
    for row in (odd, spaced):
        assert (row["status"], row["message"]) == ("not_checked", "Livermore doesn't check this stock.")
    assert odd["symbol"] == "Q1W2E3R4T"
    assert rows(world)[0].symbol == "NVDA" and len(rows(world)) == 1


def test_the_real_scan_path_reads_through_the_routes_cache(world):
    """`_scan_sync` as written (not the fake): the signal-scan route's cached
    answer, read in its own session on the test database."""
    from app.api.routes import signal_scan as scan_route

    scan_route._cache.clear()
    result = REAL_SCAN_SYNC("AAPL")
    assert result.status == "no_data" and result.symbol == "AAPL"
    assert any(key[0] == "AAPL" for key in scan_route._cache)
    scan_route._cache.clear()


# --- D17: on Today, "unusual today" has to mean new ------------------------
# A filing's lead marks a card only while the filing is at most
# NEW_FILING_DAYS (7) calendar days older than the row's session; the scan's
# unusual reading always does. `unusual` keeps its meaning (either, any age).

def _check(session=SESSION, lead=True, filed="2026-12-17"):
    return SimpleNamespace(session_date=session, finding_unusual=lead,
                           finding={"latest": {"filed": filed}} if filed is not None else {"latest": {}})


@pytest.mark.parametrize("filed,new", [
    ("2026-12-17", True),    # 7 days before the session: in
    ("2026-12-16", False),   # 8 days: out
    ("2026-12-24", True),    # the session's own day
    ("2026-12-28", True),    # filed after the session, before the next close
    (None, False),           # no filed date: out
    ("not a date", False),
])
def test_REGRESSION_a_filing_lead_is_new_only_within_seven_days_of_the_session(filed, new):
    """Jimmy's account read "6 of your 8 stocks have something unusual": most
    were leads in quarterly filings filed weeks earlier, which would mark the
    same card every day until the next quarter."""
    row = _check(filed=filed)
    assert route.NEW_FILING_DAYS == 7
    assert route.finding_is_new(row, route._finding_filed(row)) is new


def test_no_lead_is_never_new_however_recent_the_filing():
    row = _check(lead=False, filed="2026-12-23")
    assert route.finding_is_new(row, route._finding_filed(row)) is False


def test_the_route_marks_a_new_filing_and_a_scan_but_not_an_old_filing(world):
    world.findings["NVDA"], world.scans["NVDA"] = filing("NVDA", True, filed="2026-12-17"), scan("NVDA", False)
    world.findings["AAPL"], world.scans["AAPL"] = filing("AAPL", True, filed="2026-12-16"), scan("AAPL", False)
    world.findings["MSFT"], world.scans["MSFT"] = filing("MSFT", True, filed="2026-11-19"), scan("MSFT", True)
    world.findings["CRM"], world.scans["CRM"] = filing("CRM", True, filed=None), scan("CRM", False)
    run(["NVDA", "AAPL", "MSFT", "CRM"])
    nvda, aapl, msft, crm = ask(world, ["NVDA", "AAPL", "MSFT", "CRM"]).json()["rows"]
    # 7 days: a new filing, marked.
    assert (nvda["unusual"], nvda["unusual_new"], nvda["finding_new"], nvda["finding_filed"]) == (
        True, True, True, "2026-12-17")
    # 8 days: still `unusual` (unchanged meaning), not new, not marked.
    assert (aapl["unusual"], aapl["unusual_new"], aapl["finding_new"], aapl["finding_filed"]) == (
        True, False, False, "2026-12-16")
    # An unusual scan with an old filing: marked, for the scan only.
    assert (msft["unusual_new"], msft["finding_new"], msft["scan_unusual"]) == (True, False, True)
    # No filed date: not new.
    assert (crm["unusual"], crm["unusual_new"], crm["finding_filed"]) == (True, False, None)
