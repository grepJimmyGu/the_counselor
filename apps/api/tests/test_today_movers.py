"""Revamp E2 — Market today's top 3 and bottom 3 members.

Every number below is worked by hand from the stored rows.

The clock is Monday 2026-12-07, 10:00 New York time; the last completed
session is Friday Dec 4. ^GSPC is stored on weekdays Nov 2 – Dec 4 (no row on
Thanksgiving, Nov 26), the calendar for counting sessions.

Ten members, A to J. Closes stored on Mon Nov 2 (start), Thu Dec 3 and
Fri Dec 4:

    member  Nov 2   Dec 3   Dec 4   Dec 4 ÷ Nov 2 − 1
    A       100     109     110     +10%
    B       100     104     105     +5%
    C       100     100     101     +1%
    D       100     100      99     −1%
    E       100      96      95     −5%
    F       100      91      90     −10%
    G        —      119     120     no close on Nov 2: not ranked
    H       100      —       —      stored prices stop on Dec 2 (130): no end close
    I       100     101     102     +2%
    J       600     205     206     a 3-for-1 split on Nov 20 (recorded 3.0):
                                    206 × 3 ÷ 600 − 1 = +3%

Dec 4 has 9 of 10 members stored, the 90% needed, so it is the end.
Ranked 8 of 10. Top: A +10%, B +5%, J +3%. Bottom: F −10%, E −5%, D −1%.

Live end (quotes from Dec 7, 9:55): A 121 (+21%), B 103 (+3%), C 100 (0%),
D 98 (−2%), E 94 (−6%), F 80 (−20%), I 104 (+4%), J 210 (210 × 3 ÷ 600 − 1 =
+5%), H 130; G's quote is from 2025-09-12, an old session: no current price.
From Nov 2: G has no current price; H has a Nov 2 close and a current quote,
so it is ranked: 130 ÷ 100 − 1 = +30%.
    ranked 9: H +30%, A +21%, J +5%, I +4%, B +3%, C 0%, D −2%, E −6%, F −20%
    Top: H, A, J. Bottom: F, E, D.
1D (no start): each quote's own change, price ÷ (price − change) − 1:
    A 121, change +1.21 → 121 ÷ 119.79 − 1 = +1.0101%; others change 0 → 0%,
    except F 80, change −8 → 80 ÷ 88 − 1 = −9.0909%.
1D on stored closes (when the quotes don't come): Dec 3 → Dec 4, C +1% first.
"""
from __future__ import annotations

import asyncio
from datetime import date, datetime, timedelta, timezone
from types import SimpleNamespace
from typing import Dict, List

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine, event, func, select
from sqlalchemy.orm import Session, sessionmaker
from sqlalchemy.pool import StaticPool

from app.api.routes import today as routes
from app.db.migrations import run_startup_migrations
from app.db.session import Base, get_db
from app.main import app
from app.models.data_fetch_log import DataFetchLog
from app.models.price_bar import PriceBar
from app.services import today_markets_service as markets_svc

NOW = datetime(2026, 12, 7, 15, 0, tzinfo=timezone.utc)
QUOTED = datetime(2026, 12, 7, 14, 55, tzinfo=timezone.utc)
MEMBERS = list("ABCDEFGHIJ")
NOV2, DEC2, DEC3, DEC4 = date(2026, 11, 2), date(2026, 12, 2), date(2026, 12, 3), date(2026, 12, 4)

CLOSES = {
    "A": {NOV2: 100, DEC3: 109, DEC4: 110},
    "B": {NOV2: 100, DEC3: 104, DEC4: 105},
    "C": {NOV2: 100, DEC3: 100, DEC4: 101},
    "D": {NOV2: 100, DEC3: 100, DEC4: 99},
    "E": {NOV2: 100, DEC3: 96, DEC4: 95},
    "F": {NOV2: 100, DEC3: 91, DEC4: 90},
    "G": {DEC3: 119, DEC4: 120},
    "H": {NOV2: 100, DEC2: 130},
    "I": {NOV2: 100, DEC3: 101, DEC4: 102},
    "J": {NOV2: 600, date(2026, 11, 20): 200, DEC3: 205, DEC4: 206},
}


def bar(db, symbol, day, close, split=1.0):
    db.add(PriceBar(symbol=symbol, trading_date=day, open=close, high=close, low=close, close=close,
                    adjusted_close=close, volume=0, dividend_amount=0.0, split_coefficient=split,
                    source="test", fetched_at=datetime(2026, 12, 1)))


@pytest.fixture
def engine():
    eng = create_engine("sqlite://", connect_args={"check_same_thread": False}, poolclass=StaticPool, future=True)
    Base.metadata.create_all(bind=eng)
    run_startup_migrations(eng)
    yield eng
    eng.dispose()


@pytest.fixture
def db(engine) -> Session:
    session = sessionmaker(bind=engine, autoflush=False, autocommit=False, future=True)()
    d = NOV2
    while d <= DEC4:
        if d.weekday() < 5 and d != date(2026, 11, 26):
            bar(session, "^GSPC", d, 7000.0)
        d += timedelta(days=1)
    for symbol, closes in CLOSES.items():
        for day, close in closes.items():
            bar(session, symbol, day, float(close), split=3.0 if (symbol, day) == ("J", date(2026, 11, 20)) else 1.0)
    session.commit()
    markets_svc._stored.clear()
    routes._movers_cache.clear()
    try:
        yield session
    finally:
        session.close()


def quote(price: float, change: float = 0.0, at: datetime = QUOTED):
    return SimpleNamespace(price=price, change=change, as_of=at.timestamp(), checked_at=NOW.timestamp())


QUOTES = {"A": quote(121, 1.21), "B": quote(103), "C": quote(100), "D": quote(98), "E": quote(94),
          "F": quote(80, -8), "G": quote(118, 0, datetime(2025, 9, 12, 20, 0, tzinfo=timezone.utc)),
          "H": quote(130), "I": quote(104), "J": quote(210)}


class Quotes:
    def __init__(self, quotes, db):
        self.quotes, self.db, self.calls = quotes, db, 0

    async def get_quotes(self, symbols, max_age=None):
        self.calls += 1
        assert not self.db.in_transaction()  # trap 13
        return {s: self.quotes[s] for s in symbols if s in self.quotes}


@pytest.fixture
def api(db: Session, monkeypatch):
    state = SimpleNamespace(quotes=Quotes(dict(QUOTES), db))
    monkeypatch.setattr(routes, "list_members", lambda: list(MEMBERS))
    monkeypatch.setattr(routes, "_quotes", lambda: state.quotes)
    monkeypatch.setattr(routes, "_now", lambda: NOW)

    def _db():
        yield db

    app.dependency_overrides[get_db] = _db
    state.http = TestClient(app)
    yield state
    app.dependency_overrides.pop(get_db, None)


def movers(api, entry="sp500", **params) -> dict:
    r = api.http.get(f"/api/today/markets/{entry}/movers", params={k: v.isoformat() for k, v in params.items()})
    assert r.status_code == 200, r.text
    return r.json()


def picks(rows: List[dict]) -> List[tuple]:
    return [(m["symbol"], round(m["change_pct"], 6)) for m in rows]


# ── a past end: stored closes ────────────────────────────────────────────────


def test_a_past_range_ranks_stored_closes_on_one_basis(api) -> None:
    body = movers(api, start=NOV2, end=DEC4)
    assert body["members"] == "large_company_list"
    assert body["members_label"] == "Livermore's large-company list"
    assert body["members_as_of"] == "2026-05-20"
    assert (body["member_count"], body["ranked"]) == (10, 8)
    assert body["not_ranked"] == {"no_start_close": 1, "no_end_close": 1, "no_current_price": 0}
    assert (body["start"], body["end_requested"], body["end_used"], body["end_is_live"]) == (
        "2026-11-02", "2026-12-04", "2026-12-04", False)
    assert picks(body["top"]) == [("A", 0.1), ("B", 0.05), ("J", 0.03)]
    assert picks(body["bottom"]) == [("F", -0.1), ("E", -0.05), ("D", -0.01)]
    j = body["top"][2]
    assert (j["start_close"], j["end_close"]) == (200.0, 206.0)  # 600 on today's share basis
    assert body["warnings"] == [] and body["reason"] is None
    assert body["basis_text"] == "Price change as traded, adjusted for splits. Dividends are not included."


def test_when_too_few_members_have_the_end_it_steps_back_and_says_so(api, db: Session) -> None:
    db.query(PriceBar).filter(PriceBar.symbol.in_(["A", "B"]), PriceBar.trading_date == DEC4).delete()
    db.commit()
    body = movers(api, start=NOV2, end=DEC4)
    assert body["end_used"] == "2026-12-03"
    assert body["warnings"] == ["Ranked through Dec 3, 2026, the latest day most members have a stored close."]
    assert picks(body["top"])[0] == ("A", 0.09)


def test_an_end_too_far_past_the_stored_prices_is_refused(api) -> None:
    body = movers(api, start=NOV2, end=date(2026, 12, 10))
    assert body["top"] == [] and body["bottom"] == []
    assert body["reason"] == ("Members' stored prices run through Dec 4, 2026, 4 sessions before Dec 10, 2026; "
                              "a ranking that old isn't the range shown.")


def test_too_few_ranked_shows_no_stocks(api) -> None:
    body = movers(api, start=date(2026, 11, 3), end=DEC4)
    assert body["ranked"] == 0 and body["top"] == []
    assert body["reason"] == "Only 0 of 10 members have prices at both ends, too few to rank fairly."


# ── the latest price ─────────────────────────────────────────────────────────


def test_a_range_ending_now_ranks_each_members_live_quote(api) -> None:
    body = movers(api, start=NOV2)
    assert body["end_is_live"] is True
    assert body["end_used"] == "2026-12-07" and body["end_requested"] is None
    assert body["quotes_as_of"].startswith("2026-12-07T14:55")
    assert (body["ranked"], body["not_ranked"]) == (9, {"no_start_close": 0, "no_end_close": 0, "no_current_price": 1})
    assert picks(body["top"]) == [("H", 0.3), ("A", 0.21), ("J", 0.05)]
    assert picks(body["bottom"]) == [("F", -0.2), ("E", -0.06), ("D", -0.02)]
    assert body["top"][2]["start_close"] == 200.0 and body["top"][2]["end_close"] == 210.0


def test_1d_is_each_quotes_own_change(api) -> None:
    body = movers(api)
    assert body["start"] is None and body["end_is_live"] is True
    assert body["ranked"] == 9
    assert picks(body["top"])[0] == ("A", round(121 / 119.79 - 1, 6))
    assert picks(body["bottom"])[0] == ("F", round(80 / 88 - 1, 6))
    assert body["bottom"][0]["start_close"] == 88.0


def test_a_slow_quote_lookup_falls_back_to_stored_closes_and_says_so(api, monkeypatch) -> None:
    class Slow:
        async def get_quotes(self, symbols, max_age=None):
            await asyncio.sleep(5)

    monkeypatch.setattr(routes, "_quotes", lambda: Slow())
    monkeypatch.setattr(routes, "MOVERS_QUOTE_WAIT_SECONDS", 0.05)
    body = movers(api, start=NOV2)
    assert body["end_is_live"] is False and body["end_used"] == "2026-12-04"
    assert body["warnings"][0] == "Latest prices didn't arrive in time; ranked on stored closes instead."
    assert picks(body["top"]) == [("A", 0.1), ("B", 0.05), ("J", 0.03)]
    # 1D falls back to the last two sessions most members have: Dec 3 → Dec 4.
    one_day = movers(api)
    assert one_day["start"] == "2026-12-03" and one_day["end_used"] == "2026-12-04"
    # Dec 3 → Dec 4: C 100 → 101 (+1%) beats I +0.990%, B +0.962%, A +0.917%.
    assert picks(one_day["top"])[0] == ("C", 0.01)


def test_a_failing_quote_lookup_says_so(api, monkeypatch) -> None:
    class Down:
        async def get_quotes(self, symbols, max_age=None):
            raise RuntimeError("down")

    monkeypatch.setattr(routes, "_quotes", lambda: Down())
    assert movers(api, start=NOV2)["warnings"][0] == "Latest prices couldn't be fetched; ranked on stored closes instead."


# ── the rest ─────────────────────────────────────────────────────────────────


def test_an_entry_without_a_member_list_says_why(api) -> None:
    body = movers(api, entry="dow")
    assert body["members"] is None and body["top"] == []
    assert body["reason"] == "Livermore has no member list for this index."
    assert movers(api, entry="gld")["reason"] == "Livermore has no list of this fund's holdings."


def test_bad_dates_are_refused(api) -> None:
    get = api.http.get
    assert get("/api/today/markets/sp500/movers", params={"end": "2026-12-04"}).status_code == 422
    assert get("/api/today/markets/sp500/movers", params={"start": "2026-12-04", "end": "2026-12-04"}).status_code == 422
    assert get("/api/today/markets/nope/movers").status_code == 404


def test_the_stored_path_writes_nothing_and_asks_no_provider(api, db: Session) -> None:
    def counts():
        return (db.execute(select(func.count()).select_from(PriceBar)).scalar(),
                db.execute(select(func.count()).select_from(DataFetchLog)).scalar())

    before = counts()
    movers(api, start=NOV2, end=DEC4)
    assert api.quotes.calls == 0
    movers(api, start=NOV2)
    movers(api)
    assert counts() == before


def test_the_number_of_queries_does_not_grow_with_the_members(api, engine, monkeypatch) -> None:
    statements: List[str] = []

    def count(conn, cursor, statement, *args):
        statements.append(statement)

    event.listen(engine, "before_cursor_execute", count)
    try:
        def run(members):
            statements.clear()
            routes._movers_cache.clear()
            markets_svc._stored.clear()
            monkeypatch.setattr(routes, "list_members", lambda: list(members))
            movers(api, start=NOV2, end=DEC4)
            return len(statements)

        assert run(MEMBERS[:5]) == run(MEMBERS)
    finally:
        event.remove(engine, "before_cursor_execute", count)


def test_a_repeated_stored_ranking_comes_from_the_cache(api, engine) -> None:
    movers(api, start=NOV2, end=DEC4)
    statements: List[str] = []
    event.listen(engine, "before_cursor_execute", lambda *a: statements.append(a[2]))
    movers(api, start=NOV2, end=DEC4)
    # Only the names of the six shown are read again.
    assert len(statements) == 1
