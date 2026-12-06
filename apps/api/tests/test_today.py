"""Revamp C1 — /api/today: today's move against a normal day, and where
money moved. Every number below is worked by hand from the stored bars.

The clock is Wednesday 2026-12-09, 10:00 New York time, so the last
completed session is Tuesday 2026-12-08.

AAA (ordinary). Fifteen sessions to Dec 8, each H 102, L 99, C 100, except
Dec 4: H 106, L 104, C 105, and Dec 7 (after it): H 104, L 101, C 102.
  True ranges, 14 of them (the first bar only gives a prior close):
    ordinary day after a 100 close: max(3, |102−100|, |99−100|) = 3
    Dec 4:  max(106−104, |106−100|, |104−100|) = max(2, 6, 4) = 6
    Dec 7:  max(104−101, |104−105|, |101−105|) = max(3, 1, 4) = 4
    Dec 8:  max(102−99, |102−102|, |99−102|)   = max(3, 0, 3) = 3
  11 ordinary days × 3 = 33; + 6 + 4 + 3 = 46; ÷ 14 = 3.285714…
  range % = 3.285714 ÷ 100 (Dec 8 close) = 0.03285714
  Quote 103.00 with change +3.00 → prior close 100.00, move +3.0%
  ratio = 0.03 ÷ 0.03285714 = 0.913043…

SPL (a 2-for-1 split inside the window, on Dec 1). Before it, raw H 204,
L 198, C 200 with adjusted close 100 (factor ½ → H 102, L 99); from it,
raw H 102, L 99, C 100, adjusted 100. Every adjusted true range is 3, so
range 3.00, range % 0.03; unadjusted, Dec 1 alone would read |102−200| = 98.
  Quote 97.00, change −3.00 → prior 100.00, move −3.0%, ratio −1.0.

OLD (stored bars stop at Dec 3; SPY's at Dec 8). Same shape as SPL after the
split: range 3.00 through Dec 3, flagged `range_behind`.
  Quote 106.00, change +6.00 → move +6.0%, ratio 2.0, but flagged.

XLK, three weeks (Thanksgiving Nov 26 is absent):
  week of Nov 23 (Nov 23–25, 27: 4 sessions): H 11, L 9, three days C 9.5
    (multiplier (19−20)/2 = −0.5) volume 100, one day C 10 (0) volume 300
    → (−0.5·100·3 + 0) ÷ 600 = −0.25
  week of Nov 30 (5 sessions): H 11, L 9, C 10.5 (+0.5), volume 100 → +0.5
  week of Dec 7 (Dec 7–8 so far, 2 sessions): H 11, L 9, C 11 (+1) → +1.0
  5-day return: Dec 8 close 11 ÷ Dec 1 close 10.5 − 1 = +4.7619%
"""
from __future__ import annotations

from datetime import date, datetime, timedelta, timezone
from types import SimpleNamespace
from typing import Dict, List
from unittest.mock import AsyncMock

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import Session, sessionmaker
from sqlalchemy.pool import StaticPool

from app.api.routes import today as routes
from app.db.migrations import run_startup_migrations
from app.db.session import Base, get_db
from app.main import app
from app.models.price_bar import PriceBar
from app.models.symbol import SymbolCache
from app.services import today_service as svc
from app.services.live_quote_service import LiveQuoteService

NOW = datetime(2026, 12, 9, 15, 0, tzinfo=timezone.utc)   # Wed 10:00 ET
SATURDAY = datetime(2026, 12, 12, 16, 0, tzinfo=timezone.utc)
FRIDAY_CLOSE = datetime(2026, 12, 11, 21, 0, tzinfo=timezone.utc)  # Fri 16:00 ET


def sessions(end: date, n: int, skip=()) -> List[date]:
    out, d = [], end
    while len(out) < n:
        if d.weekday() < 5 and d not in skip:
            out.append(d)
        d -= timedelta(days=1)
    return out[::-1]


def bar(db, symbol, day, high, low, close, adj=None, volume=1_000_000):
    db.add(PriceBar(symbol=symbol, trading_date=day, open=close, high=high, low=low, close=close,
                    adjusted_close=adj if adj is not None else close, volume=volume,
                    dividend_amount=0.0, split_coefficient=1.0, source="test", fetched_at=datetime(2026, 12, 1)))


@pytest.fixture
def db() -> Session:
    engine = create_engine("sqlite://", connect_args={"check_same_thread": False}, poolclass=StaticPool, future=True)
    Base.metadata.create_all(bind=engine)
    run_startup_migrations(engine)
    session = sessionmaker(bind=engine, autoflush=False, autocommit=False, future=True)()
    try:
        yield session
    finally:
        session.close()
        engine.dispose()


@pytest.fixture
def stored(db: Session) -> Session:
    for d in sessions(date(2026, 12, 8), 15):
        if d == date(2026, 12, 4):
            bar(db, "AAA", d, 106, 104, 105)
        elif d == date(2026, 12, 7):
            bar(db, "AAA", d, 104, 101, 102)
        else:
            bar(db, "AAA", d, 102, 99, 100)
        if d < date(2026, 12, 1):
            bar(db, "SPL", d, 204, 198, 200, adj=100)
        else:
            bar(db, "SPL", d, 102, 99, 100)
        bar(db, "SPY", d, 601, 599, 600)
    for d in sessions(date(2026, 12, 3), 15):
        bar(db, "OLD", d, 102, 99, 100)
    thanksgiving = date(2026, 11, 26)
    for d in sessions(date(2026, 11, 27), 4, skip={thanksgiving}):
        if d == date(2026, 11, 27):
            bar(db, "XLK", d, 11, 9, 10, volume=300)
        else:
            bar(db, "XLK", d, 11, 9, 9.5, volume=100)
    for d in sessions(date(2026, 12, 4), 5):
        bar(db, "XLK", d, 11, 9, 10.5, volume=100)
    for d in (date(2026, 12, 7), date(2026, 12, 8)):
        bar(db, "XLK", d, 11, 9, 11, volume=100)
    db.commit()
    return db


def q(price: float, change: float, as_of: datetime = NOW - timedelta(minutes=16)):
    return SimpleNamespace(price=price, change=change, as_of=as_of.timestamp(), checked_at=NOW.timestamp())


class Quotes:
    def __init__(self, quotes: Dict[str, object], db: Session = None):
        self.quotes, self.db, self.calls = quotes, db, []

    async def get_quotes(self, symbols, max_age=None):
        self.calls.append(list(symbols))
        # The request's DB session is closed before this await (trap 13).
        if self.db is not None:
            assert not self.db.in_transaction()
        return {s: self.quotes[s] for s in symbols if s in self.quotes}


@pytest.fixture
def client(stored: Session, monkeypatch):
    svc._sector_cache.clear()
    quotes = Quotes({"AAA": q(103, 3), "SPL": q(97, -3), "OLD": q(106, 6)}, db=stored)
    monkeypatch.setattr(routes, "_quotes", lambda: quotes)
    monkeypatch.setattr(routes, "_now", lambda: NOW)

    def _db():
        yield stored

    app.dependency_overrides[get_db] = _db
    yield SimpleNamespace(http=TestClient(app), quotes=quotes, db=stored)
    app.dependency_overrides.pop(get_db, None)
    svc._sector_cache.clear()


def by_symbol(body):
    return {m["symbol"]: m for m in body["moves"]}


# ── the three symbols ────────────────────────────────────────────────────────


def test_three_symbols_match_the_hand_calculation(client) -> None:
    r = client.http.get("/api/today/moves", params={"symbols": "aaa,SPL, OLD,aaa"})
    assert r.status_code == 200, r.text
    m = by_symbol(r.json())
    assert list(m) == ["AAA", "SPL", "OLD"]  # uppercased, de-duplicated, in order

    aaa = m["AAA"]
    assert aaa["range"] == pytest.approx(46 / 14)
    assert aaa["range_pct"] == pytest.approx(46 / 14 / 100)
    assert (aaa["price"], aaa["previous_close"]) == (103, 100)
    assert aaa["move_pct"] == pytest.approx(0.03)
    assert aaa["ratio"] == pytest.approx(0.03 / (46 / 1400))
    assert aaa["range_through"] == "2026-12-08" and aaa["range_sessions"] == 14
    assert aaa["range_behind"] is False
    assert aaa["session_date"] == "2026-12-09"

    spl = m["SPL"]
    assert spl["range"] == pytest.approx(3.0)  # adjusted: the split is not a range
    assert spl["ratio"] == pytest.approx(-1.0)

    old = m["OLD"]
    assert old["range"] == pytest.approx(3.0) and old["range_through"] == "2026-12-03"
    assert old["range_behind"] is True and old["ratio"] == pytest.approx(2.0)
    assert r.json()["market_open"] is True


def test_todays_partial_session_is_never_in_the_range(client) -> None:
    # A bar dated today (Dec 9) in storage is not a completed session.
    bar(client.db, "AAA", date(2026, 12, 9), 140, 60, 100)
    client.db.commit()
    m = by_symbol(client.http.get("/api/today/moves", params={"symbols": "AAA"}).json())
    assert m["AAA"]["range"] == pytest.approx(46 / 14)
    assert m["AAA"]["range_through"] == "2026-12-08"


def test_a_saturday_read_says_the_move_is_fridays(client, monkeypatch) -> None:
    monkeypatch.setattr(routes, "_now", lambda: SATURDAY)
    client.quotes.quotes["AAA"] = q(103, 3, as_of=FRIDAY_CLOSE)
    body = client.http.get("/api/today/moves", params={"symbols": "AAA"}).json()
    assert body["market_open"] is False
    assert body["moves"][0]["session_date"] == "2026-12-11"
    assert body["moves"][0]["quote_as_of"].startswith("2026-12-11T21:00:00")


def test_missing_price_or_history_says_why(client) -> None:
    m = by_symbol(client.http.get("/api/today/moves", params={"symbols": "AAA,ZZZZ"}).json())
    assert m["ZZZZ"]["ratio"] is None and m["ZZZZ"]["reason"] == "No price for this symbol right now."


@pytest.mark.parametrize("bad", ["", " , ", "AAPL;DROP", "../x", ",".join(f"S{i}" for i in range(51))])
def test_symbols_are_checked_and_capped(client, bad) -> None:
    r = client.http.get("/api/today/moves", params={"symbols": bad})
    assert r.status_code == 422
    assert client.quotes.calls == []  # nothing reached the provider


def test_fifty_symbols_is_the_cap(client) -> None:
    ok = client.http.get("/api/today/moves", params={"symbols": ",".join(f"S{i}" for i in range(50))})
    assert ok.status_code == 200
    assert len(client.quotes.calls[0]) == 50


def test_signed_out_is_fine(client) -> None:
    # No Authorization header anywhere above; the routes are public.
    assert client.http.get("/api/today/sectors").status_code == 200


# ── the sector ───────────────────────────────────────────────────────────────


def test_xlk_weeks_match_the_hand_calculation(client) -> None:
    rows = {r["etf"]: r for r in client.http.get("/api/today/sectors").json()}
    assert len(rows) == 11
    xlk = rows["XLK"]
    assert xlk["sector"] == "Information Technology" and xlk["as_of"] == "2026-12-08"
    weeks = xlk["weeks"]
    assert [(w["week_start"], w["week_end"], w["sessions"]) for w in weeks] == [
        ("2026-11-23", "2026-11-27", 4), ("2026-11-30", "2026-12-04", 5), ("2026-12-07", "2026-12-08", 2)]
    assert [w["cmf"] for w in weeks] == pytest.approx([-0.25, 0.5, 1.0])
    assert xlk["return_5d"] == pytest.approx(11 / 10.5 - 1)
    assert rows["XLU"]["weeks"] == [] and rows["XLU"]["reason"]


def test_sectors_are_computed_once_per_stored_session(client, monkeypatch) -> None:
    calls = []
    real = svc.load_bars
    monkeypatch.setattr(svc, "load_bars", lambda *a, **k: calls.append(1) or real(*a, **k))
    client.http.get("/api/today/sectors")
    client.http.get("/api/today/sectors")
    assert len(calls) == 1
    # A new session stored: computed again.
    bar(client.db, "XLK", date(2026, 12, 9), 11, 9, 10)
    client.db.commit()
    client.http.get("/api/today/sectors")
    assert len(calls) == 2


def test_a_sectors_stocks_are_its_full_sp500_membership_ranked(client, monkeypatch) -> None:
    members = svc.sector_members("XLK")
    assert "NVDA" in members and "AAPL" in members and "JPM" not in members
    monkeypatch.setattr(svc, "sector_members", lambda etf: ["AAA", "SPL", "OLD", "ZZZZ"])
    body = client.http.get("/api/today/sectors/xlk/stocks", params={"limit": 4}).json()
    # C1b: the label says what the list is (it is not the S&P 500).
    assert body["universe_count"] == 4 and body["universe"] == "Livermore's large-company list"
    assert body["unassigned"] == len(svc.unassigned())
    # |1.0| for SPL before |0.913| for AAA; OLD's ratio of 2.0 is over a range
    # that is behind, so it comes after the current ones, flagged; no price last.
    assert [s["symbol"] for s in body["stocks"]] == ["SPL", "AAA", "OLD", "ZZZZ"]
    assert body["stocks"][2]["range_behind"] is True
    assert client.http.get("/api/today/sectors/XYZ/stocks").status_code == 404
    assert client.http.get("/api/today/sectors/XLK/stocks", params={"limit": 51}).status_code == 422


# ── the largest ──────────────────────────────────────────────────────────────


def test_largest_says_how_old_each_value_is_and_what_is_missing(client) -> None:
    db = client.db
    db.add(SymbolCache(symbol="AAPL", name="Apple", market_cap=4.1e12, fundamentals_updated_at=datetime(2026, 12, 1)))
    db.add(SymbolCache(symbol="NVDA", name="NVIDIA", market_cap=3.4e12, fundamentals_updated_at=datetime(2026, 11, 20)))
    db.add(SymbolCache(symbol="MSFT", name="Microsoft", market_cap=None))
    db.add(SymbolCache(symbol="NOTSPX", name="Not in the index", market_cap=9e12))
    db.commit()
    client.quotes.quotes["AAPL"] = q(345.0, -1.0)
    body = client.http.get("/api/today/largest", params={"limit": 2}).json()
    assert [c["symbol"] for c in body["companies"]] == ["AAPL", "NVDA"]
    assert body["companies"][0]["market_cap_as_of"].startswith("2026-12-01")
    assert body["oldest_as_of"].startswith("2026-11-20")
    assert body["universe_count"] == len(svc.list_members())
    assert body["missing_market_cap"] == len(svc.list_members()) - 2
    assert body["universe"] == "Livermore's large-company list"
    assert body["companies"][0]["move"]["price"] == 345.0
    assert client.http.get("/api/today/largest", params={"limit": 31}).status_code == 422


# ── the provider ─────────────────────────────────────────────────────────────


def test_a_warm_quote_cache_means_no_provider_call(client, monkeypatch) -> None:
    fmp = AsyncMock()
    fmp.get_quotes_batch = AsyncMock(return_value=[
        {"symbol": "AAA", "price": 103.0, "change": 3.0, "changesPercentage": 3.0, "timestamp": int(NOW.timestamp())},
    ])
    real = LiveQuoteService(fmp=fmp, provider="fmp")
    monkeypatch.setattr(routes, "_quotes", lambda: real)
    first = by_symbol(client.http.get("/api/today/moves", params={"symbols": "AAA"}).json())
    second = by_symbol(client.http.get("/api/today/moves", params={"symbols": "AAA"}).json())
    assert fmp.get_quotes_batch.await_count == 1
    assert first["AAA"]["ratio"] == pytest.approx(second["AAA"]["ratio"])


# ── C1b: what the lists are ─────────────────────────────────────────────────


def test_one_row_per_company_keeping_the_class_search_lists_first(client) -> None:
    db = client.db
    db.add(SymbolCache(symbol="GOOG", name="Alphabet C", market_cap=3.88e12, fundamentals_updated_at=datetime(2026, 10, 26)))
    db.add(SymbolCache(symbol="GOOGL", name="Alphabet A", market_cap=3.39e12, fundamentals_updated_at=datetime(2026, 11, 24)))
    db.commit()
    body = client.http.get("/api/today/largest", params={"limit": 5}).json()
    assert [c["symbol"] for c in body["companies"]] == ["GOOG"]
    members = svc.list_members()
    assert "GOOG" in members and "GOOGL" not in members
    assert "FOX" in members and "FOXA" not in members and "NWS" in members and "NWSA" not in members
    assert len(members) == len(svc.SP500_TICKERS) - 3  # the list itself is not shrunk


def test_names_that_trade_get_a_sector_and_the_rest_are_counted() -> None:
    assert "STX" in svc.sector_members("XLK") and "TSM" in svc.sector_members("XLK")
    assert "SNAP" in svc.sector_members("XLC") and "AIV" in svc.sector_members("XLRE")
    left = svc.unassigned()
    # 39 had no sector; 6 that trade were given one; none of the share-class
    # pairs was among them.
    assert len(left) == 33
    assert {"BK", "CMA", "CTRA", "FI", "K", "MMC", "PARA", "SBNY"} <= set(left)
    every = [s for etf, _, _ in svc.SECTORS for s in svc.sector_members(etf)]
    assert len(every) + len(left) == len(svc.list_members())
