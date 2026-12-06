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
        quotes={"GLD": quote(330.0, TODAY_QUOTE), "^GSPC": quote(7297.07, TODAY_QUOTE)},
        intraday=Intraday(chart=gspc_day_chart()),
    )
    monkeypatch.setattr(routes, "_quotes", lambda: Quotes(state.quotes, db))
    monkeypatch.setattr(routes, "_intraday", lambda: state.intraday)
    monkeypatch.setattr(routes, "_now", lambda: NOW)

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
        "1 session between Dec 3, 2026 and Dec 7, 2026 has no stored close; the line joins across them."
    ]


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
            assert e.symbol in e.short_name and "fund" in e.short_name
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


def test_missing_sessions_use_the_market_days_then_weekdays() -> None:
    # Stored market days stop on Dec 2; Dec 3 and 4 are counted as weekdays.
    assert svc.missing_sessions(date(2026, 11, 30), date(2026, 12, 7),
                                [date(2026, 12, 1), date(2026, 12, 2)]) == 4
    assert svc.missing_sessions(date(2026, 12, 4), date(2026, 12, 7), []) == 0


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


def test_the_backfill_dry_run_writes_nothing_and_a_write_skips_stored_dates(db: Session, monkeypatch) -> None:
    import importlib
    import sys as _sys
    import os as _os
    _sys.path.insert(0, _os.path.join(_os.path.dirname(__file__), _os.pardir, "scripts"))
    script = importlib.import_module("backfill_today_markets")

    class FMP:
        calls = []

        async def get_historical_eod(self, symbol, start, end):
            FMP.calls.append((start, end))
            # Overlapping chunks give the same day twice; it is kept once.
            return [{"date": "2026-11-26", "open": 1, "high": 1, "low": 1, "close": 7100.0},
                    {"date": "2026-11-30", "open": 1, "high": 1, "low": 1, "close": 7200.0}]

    import app.services.fmp_client as fmp_client
    monkeypatch.setattr(fmp_client, "FMPClient", FMP)
    bind = db.get_bind()
    monkeypatch.setattr(script, "SessionLocal", sessionmaker(bind=bind, autoflush=False, future=True))
    before = db.execute(select(func.count()).select_from(PriceBar).where(PriceBar.symbol == "^GSPC")).scalar()

    # ^GSPC has Nov 30 stored already; Nov 26 (Thanksgiving, no row in the fixture) is new.
    assert asyncio.run(script.backfill_index("^GSPC", write=False, years=11)) == 1
    assert db.execute(select(func.count()).select_from(PriceBar).where(PriceBar.symbol == "^GSPC")).scalar() == before
    assert len(FMP.calls) == 3  # 11 years asked for four at a time
    assert asyncio.run(script.backfill_index("^GSPC", write=True, years=11)) == 1
    db.expire_all()
    added = db.execute(select(PriceBar).where(PriceBar.symbol == "^GSPC", PriceBar.trading_date == date(2026, 11, 26))).scalar_one()
    assert (added.close, added.adjusted_close, added.source) == (7100.0, 7100.0, "backfill_today_markets")
    assert asyncio.run(script.backfill_index("^GSPC", write=True, years=11)) == 0
