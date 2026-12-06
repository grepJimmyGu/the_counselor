"""Revamp E1 — Market today: the catalogue and each entry's series.

Every number below is worked by hand from the stored rows.

The clock is Monday 2026-12-07, 10:00 New York time.

GLD (a fund) is stored on weekdays from 2025-11-03 to Thursday 2026-12-03,
like QQQ in production (its stored prices lag), with no row on the holidays
2025-11-27, 2025-12-25, 2026-01-01, 2026-09-07 (Labor Day) and 2026-11-26.
Every close is 200, except:
    2025-12-31  250   (the last close of 2025)
    2026-09-04  220   (the Friday before Labor Day)
    2026-11-06  275   (a Friday)
(no day moves more than 40%, so no split warning is due)
The live quote is 330, from 9:55 today (Dec 7): a session after Dec 3, so it
is the last value. Dec 4 has no stored GLD close but ^GSPC has one, so one
session is missing between them.
    1M   end Dec 7 → Nov 7 (a Saturday) → Nov 6, 275 → 330 ÷ 275 − 1 = +20%
    3M   Sep 7 (Labor Day, no row) → Sep 4, 220    → 330 ÷ 220 − 1 = +50%
    YTD  Dec 31 2025, 250                          → 330 ÷ 250 − 1 = +32%
    1Y   Dec 7 2025 (a Sunday) → Dec 5 2025, 200   → 330 ÷ 200 − 1 = +65%
    5Y   Dec 7 2021: stored history starts 2025-11-03 → not covered
With the quote from Dec 3 instead (no newer session), the last value is the
stored Dec 3 close, 200, and the range ends there: 1M starts on Nov 3, 200,
so 1M is 0%.

^GSPC (an index) is stored on weekdays 2026-11-02 to Friday 2026-12-04, at
7,010 + 10 per session (Thanksgiving has no row, so Nov 6 = 7,050,
Nov 30 = 7,200 and Dec 4 = 7,240).
    1W from daily closes (no intraday prices), quote 7,297.07 from today:
        the four stored sessions Dec 1–4 and today, measured from Nov 30:
        7,297.07 ÷ 7,200 − 1 = +1.34819%
    1D from intraday bars, previous close 7,405.98 on Dec 4, quote 7,297.07
        from today: 7,297.07 ÷ 7,405.98 − 1 = −1.47057%

Splits: SOXX split 3-for-1 on 2024-03-07 (AV records 3.0 on that day).
Closes 600, 615, then 206 → on today's basis 200, 205, 206: no cliff.
USO's 1-for-8 on 2020-04-28 records 0.125: 2.00 then 16.40 → 16.00, 16.40.
"""
from __future__ import annotations

import asyncio
from datetime import date, datetime, timedelta, timezone
from types import SimpleNamespace
from typing import Dict, List

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine, func, select
from sqlalchemy.orm import Session, sessionmaker
from sqlalchemy.pool import StaticPool

from app.api.routes import today as routes
from app.data import today_markets as catalogue
from app.db.migrations import run_startup_migrations
from app.db.session import Base, get_db
from app.main import app
from app.models.data_fetch_log import DataFetchLog
from app.models.price_bar import PriceBar
from app.services import today_markets_service as svc
from app.services.fmp_client import FMPError
from app.services.intraday_chart_service import (
    Bar,
    IntradayChart,
    IntradayChartService,
    IntradayUnavailable,
    Session as ChartSession,
    merge_bars,
)

NOW = datetime(2026, 12, 7, 15, 0, tzinfo=timezone.utc)          # Mon 10:00 ET
TODAY_QUOTE = datetime(2026, 12, 7, 14, 55, tzinfo=timezone.utc)  # 9:55 ET
THURSDAY_CLOSE = datetime(2026, 12, 3, 21, 0, tzinfo=timezone.utc)
HOLIDAYS = {date(2025, 11, 27), date(2025, 12, 25), date(2026, 1, 1), date(2026, 9, 7), date(2026, 11, 26)}


def weekdays(start: date, end: date) -> List[date]:
    out, d = [], start
    while d <= end:
        if d.weekday() < 5 and d not in HOLIDAYS:
            out.append(d)
        d += timedelta(days=1)
    return out


def bar(db, symbol, day, close, split=1.0):
    db.add(PriceBar(symbol=symbol, trading_date=day, open=close, high=close, low=close, close=close,
                    adjusted_close=close, volume=0, dividend_amount=0.0, split_coefficient=split,
                    source="test", fetched_at=datetime(2026, 12, 1)))


GLD_SPECIAL = {date(2025, 12, 31): 250.0, date(2026, 9, 4): 220.0, date(2026, 11, 6): 275.0}


@pytest.fixture
def db() -> Session:
    engine = create_engine("sqlite://", connect_args={"check_same_thread": False}, poolclass=StaticPool, future=True)
    Base.metadata.create_all(bind=engine)
    run_startup_migrations(engine)
    session = sessionmaker(bind=engine, autoflush=False, autocommit=False, future=True)()
    for d in weekdays(date(2025, 11, 3), date(2026, 12, 3)):
        bar(session, "GLD", d, GLD_SPECIAL.get(d, 200.0))
    for i, d in enumerate(weekdays(date(2026, 11, 2), date(2026, 12, 4))):
        bar(session, "^GSPC", d, 7010.0 + 10 * i)
    # EEM as production has it: stored prices stop on 2026-05-01.
    for d in weekdays(date(2025, 11, 3), date(2026, 5, 1)):
        bar(session, "EEM", d, 50.0)
    # KBE: current, with a hole from Oct 15 to Nov 13.
    for d in weekdays(date(2025, 11, 3), date(2026, 12, 4)):
        if not (date(2026, 10, 15) <= d <= date(2026, 11, 13)):
            bar(session, "KBE", d, 60.0)
    session.commit()
    svc._stored.clear()
    try:
        yield session
    finally:
        session.close()
        engine.dispose()


def quote(price: float, at: datetime):
    return SimpleNamespace(price=price, change=0.0, as_of=at.timestamp(), checked_at=NOW.timestamp())


class Quotes:
    def __init__(self, quotes: Dict[str, object], db: Session):
        self.quotes, self.db = quotes, db

    async def get_quotes(self, symbols, max_age=None):
        assert not self.db.in_transaction()  # trap 13: the session is closed first
        return {s: self.quotes[s] for s in symbols if s in self.quotes}


class Intraday:
    def __init__(self, chart=None, error=None):
        self.result, self.error, self.calls = chart, error, []

    async def chart(self, symbol, range_key):
        self.calls.append((symbol, range_key))
        if self.error:
            raise self.error
        return self.result


def gspc_day_chart() -> IntradayChart:
    bars = [Bar(time=datetime(2026, 12, 7, 14, 30, tzinfo=timezone.utc), open=7400.0, close=7350.0),
            Bar(time=datetime(2026, 12, 7, 14, 35, tzinfo=timezone.utc), open=7350.0, close=7300.0)]
    return IntradayChart(symbol="^GSPC", range="1d", interval_minutes=5,
                         sessions=[ChartSession(date=date(2026, 12, 7), bars=bars)],
                         previous_close=7405.98, previous_close_date=date(2026, 12, 4),
                         previous_close_source="official")


@pytest.fixture
def api(db: Session, monkeypatch):
    state = SimpleNamespace(
        quotes={"GLD": quote(330.0, TODAY_QUOTE), "^GSPC": quote(7297.07, TODAY_QUOTE),
                "EEM": quote(55.3, TODAY_QUOTE), "KBE": quote(61.7, TODAY_QUOTE)},
        intraday=Intraday(chart=gspc_day_chart()),
    )
    monkeypatch.setattr(routes, "_quotes", lambda: Quotes(state.quotes, db))
    monkeypatch.setattr(routes, "_intraday", lambda: state.intraday)
    monkeypatch.setattr(routes, "_now", lambda: NOW)
    routes._series_cache.clear()

    def _db():
        yield db

    app.dependency_overrides[get_db] = _db
    state.http = TestClient(app)
    yield state
    app.dependency_overrides.pop(get_db, None)


def series(api, entry_id: str, range_key: str) -> dict:
    r = api.http.get(f"/api/today/markets/{entry_id}/series", params={"range": range_key})
    assert r.status_code == 200, r.text
    return r.json()


# ── daily ranges ─────────────────────────────────────────────────────────────


@pytest.mark.parametrize("range_key, first_day, first_value, change", [
    ("1M", "2026-11-06", 275.0, 0.20),
    ("3M", "2026-09-04", 220.0, 0.50),
    ("YTD", "2025-12-31", 250.0, 0.32),
    ("1Y", "2025-12-05", 200.0, 0.65),
])
def test_each_range_starts_where_the_plan_says_and_ends_on_the_live_price(api, range_key, first_day,
                                                                          first_value, change) -> None:
    s = series(api, "gld", range_key)
    assert s["covered"] is True
    assert s["first"] == {"t": first_day, "v": first_value}
    assert s["points"][0] == s["first"]
    assert s["last"] == {"t": "2026-12-07", "v": 330.0}
    assert s["points"][-1] == s["last"]
    assert s["last_is_live"] is True
    assert s["last_at"].startswith("2026-12-07T14:55")
    assert s["change_pct"] == pytest.approx(change)
    assert s["through"] == "2026-12-03"
    assert s["interval"] == "1d"
    assert s["basis"] == "split_adjusted_close"
    assert s["basis_text"] == "Closing prices as traded, adjusted for splits. Dividends are not included."


def test_ytd_is_labelled_as_the_last_close_of_the_previous_year(api) -> None:
    assert series(api, "gld", "YTD")["first_label"] == "Last close of 2025"


def test_a_lagging_series_says_how_many_sessions_have_no_stored_close(api) -> None:
    s = series(api, "gld", "1M")
    assert s["warnings"] == [
        "1 session after Dec 3, 2026 has no stored close; the line joins across them to the latest price."
    ]


@pytest.mark.parametrize("range_key", ["1M", "3M", "6M", "YTD", "1Y"])
def test_a_series_that_stopped_months_ago_is_not_drawn_as_current(api, range_key) -> None:
    # EEM: stored to May 1, quote from Dec 7. Before the fix 1M was "Close on
    # May 1, 2026" to Dec 4: a seven-month move labelled 1M.
    s = series(api, "eem", range_key)
    assert s["covered"] is False and s["points"] == [] and s["change_pct"] is None
    assert s["reason"] == "Stored daily prices stop on May 1, 2026."
    assert s["through"] == "2026-05-01"


def test_the_week_is_not_drawn_from_a_series_that_stopped(api) -> None:
    api.intraday = Intraday(error=IntradayUnavailable("EEM"))
    s = series(api, "eem", "1W")
    assert s["covered"] is False
    assert s["reason"] == ("Prices through the day aren't available for this week. "
                           "Stored daily prices stop on May 1, 2026.")


def test_a_gap_where_the_range_begins_refuses_the_range(api) -> None:
    # KBE has no rows Oct 15 – Nov 13. 1M starts Nov 7: the last close on or
    # before it is Oct 14, 17 sessions earlier.
    s = series(api, "kbe", "1M")
    assert s["covered"] is False
    assert s["reason"] == "Stored daily prices have a gap where this range begins."


def test_a_gap_inside_the_range_is_said(api) -> None:
    s = series(api, "kbe", "3M")
    assert s["covered"] is True
    assert "No stored closes for 22 sessions between Oct 14, 2026 and Nov 16, 2026; " \
           "the line joins across them." in s["warnings"]


def test_the_catalogue_offers_what_the_series_route_draws(api) -> None:
    body = api.http.get("/api/today/markets").json()
    by_id = {e["id"]: e for e in body["entries"]}
    assert by_id["eem"]["ranges"] == ["1D", "1W"]
    assert by_id["kbe"]["ranges"] == ["1D", "1W", "3M", "6M", "YTD", "1Y"]
    for entry_id in ("gld", "eem", "kbe", "sp500", "dow"):
        for r in by_id[entry_id]["ranges"]:
            if r not in ("1D", "1W"):
                assert series(api, entry_id, r)["covered"] is True, (entry_id, r)
        for r in by_id[entry_id]["not_covered"]:
            assert series(api, entry_id, r)["covered"] is False, (entry_id, r)


def test_without_a_newer_quote_the_last_value_is_the_stored_close(api) -> None:
    api.quotes["GLD"] = quote(200.0, THURSDAY_CLOSE)
    s = series(api, "gld", "1M")
    assert s["last"] == {"t": "2026-12-03", "v": 200.0}
    assert s["last_is_live"] is False and s["last_at"] is None
    assert s["first"] == {"t": "2026-11-03", "v": 200.0}
    assert s["change_pct"] == pytest.approx(0.0)
    assert s["warnings"] == []


def test_a_range_the_history_does_not_reach_is_not_offered_and_says_where_it_starts(api) -> None:
    s = series(api, "gld", "5Y")
    assert s["covered"] is False
    assert s["points"] == [] and s["first"] is None and s["change_pct"] is None
    assert s["history_starts"] == "2025-11-03"
    assert s["reason"] == "Stored daily prices start on Nov 3, 2025, after this range begins."


def test_an_entry_with_nothing_stored_says_so(api) -> None:
    s = series(api, "dow", "1M")
    assert s["covered"] is False
    assert s["reason"] == "No daily prices are stored for this yet."


def test_an_index_is_on_its_level(api) -> None:
    s = series(api, "sp500", "1M")
    assert s["basis"] == "index_level"
    assert s["basis_text"] == "Index level at each close."
    # Nov 7 is a Saturday → Nov 6, the fifth session from Nov 2: 7,050.
    assert s["first"] == {"t": "2026-11-06", "v": 7050.0}
    assert s["change_pct"] == pytest.approx(7297.07 / 7050 - 1)
    assert s["warnings"] == []  # Dec 4 is stored, today is the live session


# ── intraday ranges ──────────────────────────────────────────────────────────


def test_1d_is_measured_from_the_previous_close_and_ends_on_the_live_price(api) -> None:
    s = series(api, "sp500", "1D")
    assert api.intraday.calls == [("^GSPC", "1d")]
    assert s["interval"] == "5min"
    assert s["first"] == {"t": "2026-12-04", "v": 7405.98}
    assert s["first_label"] == "Previous close, Dec 4, 2026"
    assert [p["v"] for p in s["points"]] == [7350.0, 7300.0]
    assert s["last"]["v"] == 7297.07 and s["last_is_live"] is True
    assert s["change_pct"] == pytest.approx(7297.07 / 7405.98 - 1)
    assert s["change_pct"] == pytest.approx(-0.0147057, abs=1e-7)
    assert s["history_starts"] == "2026-11-02"


def test_1w_without_intraday_prices_is_drawn_from_daily_closes_and_says_so(api) -> None:
    api.intraday = Intraday(error=IntradayUnavailable("^GSPC"))
    s = series(api, "sp500", "1W")
    assert s["covered"] is True and s["interval"] == "1d"
    assert [p["t"] for p in s["points"]] == ["2026-11-30", "2026-12-01", "2026-12-02", "2026-12-03",
                                             "2026-12-04", "2026-12-07"]
    assert s["first"] == {"t": "2026-11-30", "v": 7200.0}
    assert s["change_pct"] == pytest.approx(7297.07 / 7200 - 1)
    assert s["change_pct"] == pytest.approx(0.0134819, abs=1e-7)
    assert s["warnings"] == ["Prices through the day aren't available for this week. Drawn from daily closes instead."]


def test_1d_without_intraday_prices_is_not_faked(api) -> None:
    api.intraday = Intraday(error=IntradayUnavailable("^GSPC"))
    s = series(api, "sp500", "1D")
    assert s["covered"] is False and s["points"] == []
    assert s["reason"] == "Prices through the day aren't available right now."


def test_an_unknown_entry_or_range_is_refused(api) -> None:
    assert api.http.get("/api/today/markets/spx/series").status_code == 404
    assert api.http.get("/api/today/markets/gld/series", params={"range": "2Y"}).status_code == 422


def test_a_slow_quote_provider_does_not_hold_the_series(api, db: Session, monkeypatch) -> None:
    import time as _time

    class Slow:
        async def get_quotes(self, symbols, max_age=None):
            await asyncio.sleep(5)
            return {}

    monkeypatch.setattr(routes, "_quotes", lambda: Slow())
    monkeypatch.setattr(routes, "QUOTE_WAIT_SECONDS", 0.05)
    started = _time.monotonic()
    s = series(api, "gld", "1M")
    assert _time.monotonic() - started < 1.0
    assert s["last"] == {"t": "2026-12-03", "v": 200.0} and s["last_is_live"] is False
    assert s["warnings"] == [
        "1 session after Dec 3, 2026 has no stored close, and the latest price isn't available.",
        "The latest price took too long to fetch; the range ends on its last stored close or bar.",
    ]


def test_a_failing_quote_provider_is_said(api, monkeypatch) -> None:
    class Down:
        async def get_quotes(self, symbols, max_age=None):
            raise RuntimeError("FMP down")

    monkeypatch.setattr(routes, "_quotes", lambda: Down())
    s = series(api, "gld", "1M")
    assert s["last_is_live"] is False
    assert s["warnings"][-1] == "The latest price couldn't be fetched; the range ends on its last stored close or bar."


def test_a_repeated_request_is_served_from_the_finished_answer(api, monkeypatch) -> None:
    calls = []
    real = svc.daily_series
    monkeypatch.setattr(svc, "daily_series", lambda *a, **k: calls.append(1) or real(*a, **k))
    first = series(api, "gld", "10Y")
    assert series(api, "gld", "10Y") == first
    assert len(calls) == 1
    # A new quote is a new answer.
    api.quotes["GLD"] = quote(331.0, TODAY_QUOTE + timedelta(minutes=1))
    assert series(api, "gld", "1M")["last"]["v"] == 331.0


def test_1d_asks_for_the_quote_and_the_bars_together(api, db: Session, monkeypatch) -> None:
    import time as _time

    class SlowQuotes:
        async def get_quotes(self, symbols, max_age=None):
            await asyncio.sleep(0.4)
            return {"^GSPC": quote(7297.07, TODAY_QUOTE)}

    class SlowChart:
        async def chart(self, symbol, range_key):
            await asyncio.sleep(0.4)
            return gspc_day_chart()

    monkeypatch.setattr(routes, "_quotes", lambda: SlowQuotes())
    monkeypatch.setattr(routes, "_intraday", lambda: SlowChart())
    started = _time.monotonic()
    s = series(api, "sp500", "1D")
    assert _time.monotonic() - started < 0.75
    assert s["last_is_live"] is True


# ── nothing is written ───────────────────────────────────────────────────────


def test_reading_every_range_and_the_catalogue_writes_nothing(api, db: Session) -> None:
    def counts():
        return (db.execute(select(func.count()).select_from(PriceBar)).scalar(),
                db.execute(select(func.count()).select_from(DataFetchLog)).scalar())

    before = counts()
    assert api.http.get("/api/today/markets").status_code == 200
    for entry_id in ("gld", "sp500", "dow"):
        for r in svc.RANGES:
            series(api, entry_id, r)
    assert counts() == before


# ── the catalogue ────────────────────────────────────────────────────────────


def test_the_catalogue_offers_only_ranges_the_stored_history_reaches(api) -> None:
    body = api.http.get("/api/today/markets").json()
    assert body["checked_on"] == "2026-12-06"
    by_id = {e["id"]: e for e in body["entries"]}
    gld = by_id["gld"]
    assert gld["history_starts"] == "2025-11-03" and gld["through"] == "2026-12-03"
    assert gld["ranges"] == ["1D", "1W", "1M", "3M", "6M", "YTD", "1Y"]
    assert gld["not_covered"] == ["5Y", "10Y"]
    assert gld["number_is"] == "GLD fund price, in dollars" and gld["unit"] == "usd"
    dow = by_id["dow"]
    assert dow["history_starts"] is None
    assert dow["ranges"] == ["1D", "1W"]
    assert by_id["sp500"]["number_is"] == "S&P 500 index level"


def test_R27_every_card_says_what_its_number_is() -> None:
    ids = [e.id for e in catalogue.CATALOGUE]
    assert len(ids) == len(set(ids))
    for e in catalogue.CATALOGUE:
        if e.kind == catalogue.INDEX:
            assert e.symbol.startswith("^") and e.number_is.endswith("index level") and e.unit == "points"
        else:
            assert e.kind == catalogue.FUND
            assert not e.symbol.startswith("^")
            assert e.number_is == f"{e.symbol} fund price, in dollars" and e.unit == "usd"
            # Changed in E4: a fund's card name is "<what> · <ticker>", short
            # enough for one line on a card (the planning session, 2026-12-06).
            # The ticker and the dollar price say it is a fund (R27).
            assert e.short_name.endswith(f" · {e.symbol}") and len(e.short_name) <= 16
            assert e.tracks


def test_a_new_user_starts_with_the_four_broad_indexes() -> None:
    assert [e.id for e in catalogue.CATALOGUE if e.default_on] == ["sp500", "nasdaq", "dow", "russell2000"]


def test_nothing_left_out_is_in_the_catalogue() -> None:
    left_out = {s.strip() for symbols, _ in catalogue.LEFT_OUT for s in symbols.split(",")}
    assert not left_out & {e.symbol for e in catalogue.CATALOGUE}


# ── split adjustment and its guard ───────────────────────────────────────────


def test_a_split_leaves_no_cliff() -> None:
    soxx = svc.split_adjusted([(date(2024, 3, 5), 600.0, 1.0), (date(2024, 3, 6), 615.0, 1.0),
                               (date(2024, 3, 7), 206.0, 3.0)])
    assert [c.value for c in soxx] == [200.0, 205.0, 206.0]
    assert svc._jumps(soxx) == []
    uso = svc.split_adjusted([(date(2020, 4, 27), 2.00, 1.0), (date(2020, 4, 28), 16.40, 0.125)])
    assert [c.value for c in uso] == [16.0, 16.4]


def test_a_cliff_with_no_split_recorded_is_said() -> None:
    unrecorded = svc.split_adjusted([(date(2024, 3, 6), 615.0, 1.0), (date(2024, 3, 7), 206.0, 1.0)])
    assert svc._jumps(unrecorded) == [
        "2024-03-07: a one-day move of -66.5% with no split recorded. "
        "It may be a split the stored prices are missing."
    ]


@pytest.mark.parametrize("day, months, expected", [
    (date(2026, 3, 31), 1, date(2026, 2, 28)),
    (date(2024, 2, 29), 12, date(2023, 2, 28)),
    (date(2026, 12, 7), 120, date(2016, 12, 7)),
    (date(2026, 1, 15), 3, date(2025, 10, 15)),
])
def test_months_before(day, months, expected) -> None:
    assert svc.months_before(day, months) == expected


def test_market_days_are_the_stored_sessions_then_weekdays() -> None:
    days = svc.MarketDays(days=frozenset({date(2026, 12, 1), date(2026, 12, 2)}),
                          first=date(2026, 12, 1), last=date(2026, 12, 2))
    # Nov 30 is before the known days (a weekday, counted); Dec 3 and 4 after them.
    assert days.count(date(2026, 11, 27), date(2026, 12, 4)) == 5
    assert svc.missing_sessions(date(2026, 12, 4), date(2026, 12, 7), days) == 0


# ── 1W for indexes: 5-minute bars merged ─────────────────────────────────────


def test_five_minute_bars_merge_into_half_hours_from_the_open() -> None:
    day = date(2026, 12, 4)
    raw = [{"bar_time": datetime(2026, 12, 4, 9, 30) + timedelta(minutes=5 * i), "open": 100.0 + i,
            "high": 101.0 + i, "low": 99.0 + i, "close": 100.5 + i, "volume": 1.0} for i in range(78)]
    merged = merge_bars(raw, 30)
    assert len(merged) == 13
    assert merged[0] == {"bar_time": datetime(2026, 12, 4, 9, 30), "open": 100.0, "high": 106.0,
                         "low": 99.0, "close": 105.5, "volume": 6.0}
    assert merged[-1]["bar_time"] == datetime.combine(day, datetime.min.time()).replace(hour=15, minute=30)
    assert merged[-1]["close"] == 100.5 + 77


class IndexFMP:
    """FMP as production answered for ^GSPC: 30-minute bars fail."""
    def __init__(self, five_minute):
        self.five_minute, self.calls = five_minute, []

    async def fetch_intraday_bars(self, symbol, interval="15min", outputsize="compact", from_date=None, to_date=None):
        self.calls.append((interval, from_date))
        if interval == "30min":
            raise FMPError("HTTP 400")
        return self.five_minute

    async def get_historical_eod(self, symbol, from_date, to_date):
        return [{"date": "2026-11-27", "close": 7000.0}]


def test_1w_for_an_index_falls_back_to_five_minute_bars() -> None:
    days = [date(2026, 11, 30), date(2026, 12, 1), date(2026, 12, 2), date(2026, 12, 3), date(2026, 12, 4)]
    raw = [{"bar_time": datetime.combine(d, datetime.min.time()).replace(hour=9, minute=30) + timedelta(minutes=5 * i),
            "open": 7000.0, "high": 7001.0, "low": 6999.0, "close": 7000.0 + i, "volume": 0.0}
           for d in days for i in range(78)]
    fake = IndexFMP(raw)
    service = IntradayChartService(client=fake, now=lambda: datetime(2026, 12, 5, 12, 0, tzinfo=timezone.utc))
    chart = asyncio.run(service.chart("^GSPC", "1w"))
    assert fake.calls == [("30min", "2026-11-21"), ("5min", "2026-11-26")]
    assert chart.interval_minutes == 30
    assert [len(s.bars) for s in chart.sessions] == [13] * 5
    assert chart.previous_close == 7000.0 and chart.previous_close_date == date(2026, 11, 27)


# ── the backfill script ──────────────────────────────────────────────────────


def _script():
    import importlib
    import os as _os
    import sys as _sys
    _sys.path.insert(0, _os.path.join(_os.path.dirname(__file__), _os.pardir, "scripts"))
    return importlib.import_module("backfill_today_markets")


def _rows(script, closes: Dict[date, float]):
    return [script.Row(day=d, open=c, high=c + 1, low=c - 1, close=c, adjusted_close=c, volume=0)
            for d, c in sorted(closes.items())]


@pytest.fixture
def script(db: Session, monkeypatch):
    module = _script()
    monkeypatch.setattr(module, "SessionLocal", sessionmaker(bind=db.get_bind(), autoflush=False, future=True))
    return module


def _gspc_count(db) -> int:
    db.expire_all()
    return db.execute(select(func.count()).select_from(PriceBar).where(PriceBar.symbol == "^GSPC")).scalar()


def test_the_dry_run_reports_and_writes_nothing_then_a_write_inserts_only_new_dates(script, db: Session) -> None:
    # ^GSPC is stored Nov 2 – Dec 4 at 7,010 + 10 a session. The provider
    # agrees on Nov 30 (7,200) and adds Thanksgiving's date, Nov 26 (7,100).
    provider = _rows(script, {date(2026, 11, 26): 7100.0, date(2026, 11, 30): 7200.0})
    fetchers = {"index": lambda s: _async(provider), "fund": None}
    before = _gspc_count(db)

    [dry] = asyncio.run(script.run(["^GSPC"], write=False, years=11, fetchers=fetchers))
    assert (dry.returned, dry.first, dry.last, dry.stored, dry.to_insert) == (
        2, date(2026, 11, 26), date(2026, 11, 30), before, 1)
    assert dry.ok
    assert dry.listed == ["overlap with stored rows: 1 dates, 0 differ; largest difference 0.0000 "
                          "(0.0000%) on 2026-11-30 (stored 7200, provider 7200)"]
    assert _gspc_count(db) == before

    [wrote] = asyncio.run(script.run(["^GSPC"], write=True, years=11, fetchers=fetchers))
    assert wrote.ok and _gspc_count(db) == before + 1
    added = db.execute(select(PriceBar).where(PriceBar.symbol == "^GSPC",
                                              PriceBar.trading_date == date(2026, 11, 26))).scalar_one()
    assert (added.close, added.adjusted_close, added.source) == (7100.0, 7100.0, "backfill_today_markets")
    # Nov 30 was not touched.
    kept = db.execute(select(PriceBar).where(PriceBar.symbol == "^GSPC",
                                             PriceBar.trading_date == date(2026, 11, 30))).scalar_one()
    assert kept.source == "test"
    [again] = asyncio.run(script.run(["^GSPC"], write=True, years=11, fetchers=fetchers))
    assert again.to_insert == 0 and _gspc_count(db) == before + 1


async def _async(value):
    return value


def test_a_failed_check_is_reported_and_never_written(script, db: Session) -> None:
    provider = _rows(script, {date(2026, 10, 1): 7000.0, date(2026, 10, 12): 7100.0})  # a 6-weekday gap
    provider.append(script.Row(day=date(2026, 10, 12), open=1, high=1, low=2, close=3, adjusted_close=3, volume=0))
    provider.append(script.Row(day=date(2026, 11, 30), open=1, high=7300, low=7250, close=7260,
                               adjusted_close=7260, volume=0))  # stored 7,200: 0.83% apart
    fetchers = {"index": lambda s: _async(sorted(provider, key=lambda r: r.day)), "fund": None}
    before = _gspc_count(db)
    [r] = asyncio.run(script.run(["^GSPC"], write=True, years=11, fetchers=fetchers))
    assert not r.ok
    assert r.failures == [
        "1 duplicate date(s): 2026-10-12",
        "gap of 6 weekdays between 2026-10-01 and 2026-10-12",
        "gap of 34 weekdays between 2026-10-12 and 2026-11-30",
        "high 1 below low 2 on 2026-10-12",
        "1 stored close(s) differ from the provider by more than 0.1%",
    ]
    assert _gspc_count(db) == before


def test_known_closures_and_big_moves(script) -> None:
    sandy = _rows(script, {date(2012, 10, 26): 100.0, date(2012, 10, 31): 100.0})
    r = script.Report(symbol="^GSPC", kind="index")
    script.check(r, sandy, {})
    assert r.ok
    jump = _rows(script, {date(2018, 2, 2): 17.31, date(2018, 2, 5): 37.32})  # VIX, Feb 2018
    r = script.Report(symbol="^VIX", kind="index")
    script.check(r, jump, {})
    assert r.ok and r.listed == ["move +115.6% on 2018-02-05 (17.31 -> 37.32)"]
    split = _rows(script, {date(2024, 3, 6): 615.0, date(2024, 3, 7): 206.0})
    split[1].split = 3.0
    r = script.Report(symbol="SOXX", kind="fund")
    script.check(r, split, {})
    assert r.ok and r.listed == []


def test_the_script_takes_only_its_own_symbols(script) -> None:
    with pytest.raises(SystemExit):
        script.main(["--symbols", "AAPL"])


def test_the_script_never_prints_an_error_that_could_hold_a_key(script, db: Session, caplog) -> None:
    import logging as _logging

    from app.services.fmp_client import FMPError
    secret = "https://financialmodelingprep.com/stable/historical-price-eod/full?apikey=SECRET123"

    async def boom(symbol):
        raise RuntimeError(f"Client error for url {secret}")

    caplog.set_level(_logging.INFO)
    [r] = asyncio.run(script.run(["^GSPC"], write=False, years=11, fetchers={"index": boom, "fund": None}))
    assert r.failures == ["error: RuntimeError"]
    assert "SECRET123" not in caplog.text
    assert script.describe(FMPError("FMP rate limit exceeded.")) == "FMPError: FMP rate limit exceeded."
    assert _logging.getLogger("httpx").level == _logging.WARNING


def test_weekend_and_non_session_index_rows_are_listed_and_never_written(script, db: Session) -> None:
    # ^GSPC's provider dates: Dec 1-4 (no Saturday, and Nov 26 Thanksgiving absent).
    gspc = _rows(script, {date(2026, 11, 25): 7000.0, date(2026, 11, 27): 7001.0, date(2026, 11, 30): 7002.0,
                          date(2026, 12, 1): 7003.0, date(2026, 12, 2): 7004.0})
    vix = _rows(script, {date(2026, 11, 25): 18.0, date(2026, 11, 26): 18.5, date(2026, 11, 27): 19.0,
                         date(2026, 11, 28): 19.5, date(2026, 11, 30): 20.0})

    async def index(symbol):
        return gspc if symbol == "^GSPC" else vix

    [r] = asyncio.run(script.run(["^VIX"], write=True, years=11, fetchers={"index": index, "fund": None}))
    assert r.ok
    assert r.weekend == [date(2026, 11, 28)] and r.not_session == [date(2026, 11, 26)]
    assert r.returned == 5 and r.to_insert == 3
    db.expire_all()
    days = {x.trading_date for x in db.execute(select(PriceBar).where(PriceBar.symbol == "^VIX")).scalars()}
    assert days == {date(2026, 11, 25), date(2026, 11, 27), date(2026, 11, 30)}


def test_without_gspcs_dates_the_other_indexes_are_not_checked_or_written(script, db: Session) -> None:
    async def index(symbol):
        if symbol == "^GSPC":
            raise RuntimeError("Client error for url ...apikey=SECRET123")
        return _rows(script, {date(2026, 11, 30): 20.0})

    [r] = asyncio.run(script.run(["^RUT"], write=True, years=11, fetchers={"index": index, "fund": None}))
    assert r.failures == ["not checked: ^GSPC's dates, which sessions are judged by, couldn't be fetched (RuntimeError)"]
    db.expire_all()
    assert db.execute(select(func.count()).select_from(PriceBar).where(PriceBar.symbol == "^RUT")).scalar() == 0


def test_the_bars_and_the_official_closes_are_asked_for_together() -> None:
    import time as _time

    day = date(2026, 12, 4)
    bars = [{"bar_time": datetime(2026, 12, 4, 9, 30) + timedelta(minutes=5 * i), "open": 1.0, "high": 1.0,
             "low": 1.0, "close": 1.0, "volume": 0.0} for i in range(78)]

    class Slow:
        async def fetch_intraday_bars(self, symbol, **kw):
            await asyncio.sleep(0.3)
            return bars

        async def get_historical_eod(self, symbol, start, end):
            await asyncio.sleep(0.3)
            return [{"date": "2026-12-03", "close": 1.0}]

    service = IntradayChartService(client=Slow(), now=lambda: datetime(2026, 12, 4, 21, 0, tzinfo=timezone.utc))
    started = _time.monotonic()
    chart = asyncio.run(service.chart("GLD", "1d"))
    assert _time.monotonic() - started < 0.5
    assert chart.previous_close_date == date(2026, 12, 3) and chart.sessions[-1].date == day
