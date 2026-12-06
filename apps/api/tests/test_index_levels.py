"""Revamp E1b: the daily refresh keeps Market today's index levels and funds
current.

^GSPC is stored Mon 2026-11-23 to Fri 2026-12-04 except Thanksgiving
(Nov 26). The provider answers ^DJI with: Nov 25 (stored already, at a
different value: never rewritten), Nov 26 (Thanksgiving: not a session),
Nov 28 (a Saturday), Dec 3 and Dec 4 (new). So 2 rows are added.
"""
from __future__ import annotations

import asyncio
import logging
from datetime import date, datetime, timedelta
from unittest.mock import AsyncMock, patch

import pytest
from sqlalchemy import create_engine, select
from sqlalchemy.orm import Session, sessionmaker
from sqlalchemy.pool import StaticPool

import app.main as m
from app.data.today_markets import CATALOGUE, FUND
from app.db.migrations import run_startup_migrations
from app.db.session import Base
from app.models.price_bar import PriceBar
from app.services import index_levels

TODAY = date(2026, 12, 4)


def bar(db, symbol, day, close, source="test"):
    db.add(PriceBar(symbol=symbol, trading_date=day, open=close, high=close, low=close, close=close,
                    adjusted_close=close, volume=0, dividend_amount=0.0, split_coefficient=1.0,
                    source=source, fetched_at=datetime(2026, 12, 1)))


@pytest.fixture
def factory():
    engine = create_engine("sqlite://", connect_args={"check_same_thread": False}, poolclass=StaticPool, future=True)
    Base.metadata.create_all(bind=engine)
    run_startup_migrations(engine)
    make = sessionmaker(bind=engine, autoflush=False, autocommit=False, future=True)
    db = make()
    d = date(2026, 11, 23)
    while d <= TODAY:
        if d.weekday() < 5 and d != date(2026, 11, 26):
            bar(db, "^GSPC", d, 7000.0)
        d += timedelta(days=1)
    bar(db, "^DJI", date(2026, 11, 25), 50000.0, source="backfill_today_markets")
    db.commit()
    db.close()
    yield make
    engine.dispose()


def row(day: str, close: float) -> dict:
    return {"date": day, "open": close, "high": close, "low": close, "close": close}


class FMP:
    def __init__(self):
        self.calls = []

    async def get_historical_eod(self, symbol, start, end):
        self.calls.append((symbol, start, end))
        if symbol == "^DJI":
            return [row("2026-12-04", 51000.0), row("2026-12-03", 50900.0), row("2026-11-28", 1.0),
                    row("2026-11-26", 2.0), row("2026-11-25", 49999.0)]
        if symbol == "^VIX":
            raise RuntimeError("Client error for url https://financialmodelingprep.com/...?apikey=SECRET123")
        return []


def stored(make, symbol):
    db = make()
    try:
        return {r.trading_date: (r.close, r.source) for r in db.execute(
            select(PriceBar).where(PriceBar.symbol == symbol)).scalars()}
    finally:
        db.close()


def test_only_new_sessions_are_added_and_nothing_stored_is_rewritten(factory, caplog) -> None:
    caplog.set_level(logging.INFO)
    fmp = FMP()
    added = asyncio.run(index_levels.refresh(fmp, factory, TODAY))
    assert added["^DJI"] == 2
    assert stored(factory, "^DJI") == {
        date(2026, 11, 25): (50000.0, "backfill_today_markets"),   # not rewritten
        date(2026, 12, 3): (50900.0, "fmp_index"),
        date(2026, 12, 4): (51000.0, "fmp_index"),
    }
    # ^DJI's last stored day is inside the 30-day window, so 30 days are asked for.
    assert ("^DJI", "2026-11-04", "2026-12-04") in fmp.calls
    assert "^DJI from 2026-11-04: 5 rows, 2 added, 1 weekend and 1 non-session rows skipped" in caplog.text
    # One symbol failing doesn't stop the others, and its error's text (the URL, the key) is never logged.
    assert "^VIX refresh failed: RuntimeError" in caplog.text
    assert "SECRET123" not in caplog.text
    assert {c[0] for c in fmp.calls} == set(index_levels.SYMBOLS)


def test_a_second_run_adds_nothing(factory) -> None:
    asyncio.run(index_levels.refresh(FMP(), factory, TODAY))
    assert asyncio.run(index_levels.refresh(FMP(), factory, TODAY))["^DJI"] == 0


def test_after_a_quiet_stretch_it_asks_from_the_last_stored_day() -> None:
    assert index_levels.start_for(date(2026, 9, 10), TODAY) == date(2026, 9, 10)
    assert index_levels.start_for(None, TODAY) == TODAY - timedelta(days=30)


def test_the_daily_job_keeps_every_market_today_fund_current() -> None:
    asked = []

    async def ensure(self, db, symbol, required_from, force=False):
        asked.append(symbol)

    with patch("app.services.price_cache_service.PriceCacheService.ensure_history", ensure), \
            patch("app.db.session.SessionLocal"):
        asyncio.run(m._warmup_market_etfs())
    funds = [e.symbol for e in CATALOGUE if e.kind == FUND]
    assert set(funds) <= set(asked)
    assert len(asked) == len(set(asked))  # each once
    assert {"SPY", "XLK", "GLD", "VXX"} <= set(asked)  # the Market Pulse list is unchanged


def test_the_index_levels_step_never_raises_into_the_job() -> None:
    with patch("app.services.index_levels.refresh", AsyncMock(side_effect=RuntimeError("boom"))):
        asyncio.run(m._warmup_index_levels())
