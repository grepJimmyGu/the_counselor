"""No price bar is stored for a day the exchange was closed.

REGRESSION (2026-12-26): /api/data/status/AAPL and /MSFT reported
`latest_date` 2026-12-25, fetched 2026-12-26 22:00 UTC, and the 90-day trend
ended 12-24 at 345.67 and 12-25 at 345.67: a flat Christmas Day session that
never happened, feeding every average and range built on stored bars.

Cause: at 22:00 UTC the signal cron re-runs saved strategies, and
`ensure_history` stored every bar the provider's daily series held, 12-25
among them. Neither it nor `top_up` knew the exchange calendar (the codebase
had no holiday table; `last_completed_session` names Friday 12-25 on the
Saturday). The store path now refuses a bar dated on a closed day.
"""
from __future__ import annotations

from datetime import date, datetime

import pytest
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.models.price_bar import PriceBar
from app.services import market_calendar as cal
from app.services.alpha_vantage import AlphaVantageClient
from app.services.price_cache_service import PriceCacheService

CHRISTMAS = date(2026, 12, 25)


def _bar(symbol: str, day: date, close: float) -> dict:
    return {"symbol": symbol, "trading_date": day, "open": close, "high": close, "low": close,
            "close": close, "adjusted_close": close, "volume": 0 if day == CHRISTMAS else 1000}


class Provider:
    """The daily series as it came back: the 24th, then a Christmas row
    repeating its close, and a Saturday for good measure."""

    def __init__(self, symbol_days):
        self.symbol_days = symbol_days

    async def fetch_daily_adjusted(self, symbol: str, outputsize: str = "full"):
        return [_bar(symbol, day, 345.67) for day in self.symbol_days]


def _days(db: Session, symbol: str):
    db.expire_all()
    return list(db.execute(
        select(PriceBar.trading_date).where(PriceBar.symbol == symbol).order_by(PriceBar.trading_date)
    ).scalars())


def _service(days) -> PriceCacheService:
    svc = PriceCacheService(AlphaVantageClient())
    svc.client = Provider(days)  # type: ignore[assignment]
    return svc


@pytest.mark.asyncio
async def test_REGRESSION_ensure_history_does_not_store_christmas_day(db: Session):
    svc = _service([date(2026, 12, 23), date(2026, 12, 24), CHRISTMAS, date(2026, 12, 26)])
    await svc.ensure_history(db, "AAPL", required_from=date(2026, 12, 23), force=True)
    assert _days(db, "AAPL") == [date(2026, 12, 23), date(2026, 12, 24)]


@pytest.mark.asyncio
async def test_top_up_does_not_store_christmas_day(db: Session):
    db.add(PriceBar(symbol="MSFT", trading_date=date(2026, 12, 23), open=1, high=1, low=1, close=1,
                    adjusted_close=1, volume=1, dividend_amount=0.0, split_coefficient=1.0,
                    source="test", fetched_at=datetime.utcnow()))
    db.commit()
    svc = _service([date(2026, 12, 24), CHRISTMAS])
    # On Saturday 12-26 the last completed session is named as Friday 12-25.
    await svc.top_up(db, "MSFT", through=CHRISTMAS)
    assert _days(db, "MSFT") == [date(2026, 12, 23), date(2026, 12, 24)]


@pytest.mark.asyncio
async def test_a_class_share_follows_the_us_calendar_and_a_shanghai_listing_does_not(db: Session):
    await _service([date(2026, 12, 24), CHRISTMAS]).ensure_history(
        db, "BRK.B", required_from=date(2026, 12, 24), force=True)
    assert _days(db, "BRK.B") == [date(2026, 12, 24)]
    # Shanghai trades on December 25; its bar is real.
    await _service([date(2026, 12, 24), CHRISTMAS]).ensure_history(
        db, "600519.SS", required_from=date(2026, 12, 24), force=True)
    assert _days(db, "600519.SS") == [date(2026, 12, 24), CHRISTMAS]


def test_the_calendar_knows_the_closed_days():
    assert not cal.is_trading_day(CHRISTMAS)
    assert not cal.is_trading_day(date(2026, 12, 26))     # Saturday
    assert not cal.is_trading_day(date(2026, 4, 3))       # Good Friday
    assert not cal.is_trading_day(date(2026, 7, 3))       # Independence Day, observed
    assert not cal.is_trading_day(date(2027, 6, 18))      # Juneteenth, observed
    assert not cal.is_trading_day(date(2027, 12, 24))     # Christmas 2027, observed Friday
    assert not cal.is_trading_day(date(2025, 1, 9))       # day of mourning, President Carter
    # Early-close days have a real session and a real bar.
    assert cal.is_trading_day(date(2026, 12, 24))
    assert cal.is_trading_day(date(2026, 11, 27))         # the day after Thanksgiving
    # New Year's Day on a Saturday is not moved into the old year.
    assert cal.is_trading_day(date(2021, 12, 31))
    assert sorted(cal.holidays(2026)) == [
        date(2026, 1, 1), date(2026, 1, 19), date(2026, 2, 16), date(2026, 4, 3), date(2026, 5, 25),
        date(2026, 6, 19), date(2026, 7, 3), date(2026, 9, 7), date(2026, 11, 26), date(2026, 12, 25),
    ]


def test_which_symbols_follow_the_us_calendar():
    assert cal.is_us_listed("AAPL") and cal.is_us_listed("BRK.B")
    assert not cal.is_us_listed("600519.SS") and not cal.is_us_listed("000001.SZ")


def test_reconciling_does_not_put_a_closed_day_back(db: Session):
    # With Christmas kept out, 12-25 looks like a hole between the 24th and
    # the 28th; reconciling against the provider must not fill it.
    from app.services import price_basis_service as pb
    for day in (date(2026, 12, 23), date(2026, 12, 24), date(2026, 12, 28)):
        db.add(PriceBar(symbol="AAPL", trading_date=day, open=1, high=1, low=1, close=1, adjusted_close=1,
                        volume=1, dividend_amount=0.0, split_coefficient=1.0, source=pb.SOURCE,
                        fetched_at=datetime.utcnow()))
    db.commit()
    bars = [dict(_bar("AAPL", day, 1.0), volume=1, dividend_amount=0.0, split_coefficient=1.0)
            for day in (date(2026, 12, 23), date(2026, 12, 24), CHRISTMAS, date(2026, 12, 28))]
    pb.apply_provider_bars(db, "AAPL", bars, datetime.utcnow())
    db.commit()
    assert CHRISTMAS not in _days(db, "AAPL")


@pytest.mark.asyncio
async def test_a_dropped_bar_is_said_once_at_warning(db: Session, caplog, monkeypatch):
    # WARNING, because production prints INFO only for the loggers in
    # core/app_logging.INFO_LOGGERS; once per symbol and day per process,
    # because the provider can repeat the row on every fetch.
    import logging
    from app.services import price_cache_service as pcs
    monkeypatch.setattr(pcs, "_warned_closed_days", set())
    caplog.set_level(logging.WARNING, logger="app.services.price_cache_service")
    for _ in range(3):
        await _service([date(2026, 12, 24), CHRISTMAS]).ensure_history(
            db, "NVDA", required_from=date(2026, 12, 24), force=True)
    said = [r for r in caplog.records
            if "NVDA: 1 bar(s) on days the exchange was closed not stored: 2026-12-25" in r.getMessage()]
    assert len(said) == 1 and said[0].levelno == logging.WARNING


# ── Round-the-clock symbols keep their weekend and holiday bars ──────────────
#
# REGRESSION (2026-12-28): from #455 (deployed 2026-12-27) BTCUSD's Saturday,
# Sunday and US-holiday bars were refused with a WARNING each: is_us_listed
# read any symbol without a dot as US. Bitcoin trades every day; those bars
# are real. The guard now applies only to symbols on the US calendar, decided
# by the name and by the bars themselves.

SATURDAY = date(2026, 12, 26)
SUNDAY = date(2026, 12, 27)
WEEK = [date(2026, 12, 23), date(2026, 12, 24), CHRISTMAS, SATURDAY, SUNDAY, date(2026, 12, 28)]


@pytest.mark.asyncio
async def test_REGRESSION_btcusd_keeps_its_saturday_and_christmas_bars(db: Session):
    await _service(WEEK).ensure_history(db, "BTCUSD", required_from=WEEK[0], force=True)
    assert _days(db, "BTCUSD") == WEEK


@pytest.mark.asyncio
async def test_aapl_still_loses_its_saturday_and_christmas_bars(db: Session):
    await _service(WEEK).ensure_history(db, "AAPL", required_from=WEEK[0], force=True)
    assert _days(db, "AAPL") == [date(2026, 12, 23), date(2026, 12, 24), date(2026, 12, 28)]


def test_REGRESSION_reconciling_fills_btcusd_holes_on_closed_days(db: Session):
    # Stored with the weekend and Christmas refused (as from #455): reconciling
    # against the provider fills them, as holes inside the stored history.
    from app.services import price_basis_service as pb
    for day in (date(2026, 12, 23), date(2026, 12, 24), date(2026, 12, 28)):
        db.add(PriceBar(symbol="BTCUSD", trading_date=day, open=1, high=1, low=1, close=1, adjusted_close=1,
                        volume=1, dividend_amount=0.0, split_coefficient=1.0, source=pb.SOURCE,
                        fetched_at=datetime.utcnow()))
    db.commit()
    bars = [dict(_bar("BTCUSD", day, 1.0), volume=1, dividend_amount=0.0, split_coefficient=1.0) for day in WEEK]
    pb.apply_provider_bars(db, "BTCUSD", bars, datetime.utcnow())
    db.commit()
    assert _days(db, "BTCUSD") == WEEK


@pytest.mark.asyncio
async def test_a_series_with_weekend_bars_is_not_guarded_whatever_its_name(db: Session):
    # An unknown five-letter symbol whose provider series trades on weekends.
    days = [date(2026, 12, 5), date(2026, 12, 6), date(2026, 12, 12), date(2026, 12, 13)] + WEEK
    await _service(days).ensure_history(db, "ZZUSD", required_from=days[0], force=True)
    assert CHRISTMAS in _days(db, "ZZUSD") and SATURDAY in _days(db, "ZZUSD")


@pytest.mark.asyncio
async def test_the_stored_weekend_bars_count_when_the_new_batch_has_none(db: Session):
    # A small top-up holding only Christmas: the stored weekends decide.
    for day in (date(2026, 12, 5), date(2026, 12, 6), date(2026, 12, 12), date(2026, 12, 13)):
        db.add(PriceBar(symbol="ZZUSD", trading_date=day, open=1, high=1, low=1, close=1, adjusted_close=1,
                        volume=1, dividend_amount=0.0, split_coefficient=1.0, source="alpha_vantage",
                        fetched_at=datetime.utcnow()))
    db.commit()
    await _service([date(2026, 12, 24), CHRISTMAS]).top_up(db, "ZZUSD", through=CHRISTMAS)
    assert CHRISTMAS in _days(db, "ZZUSD")


@pytest.mark.asyncio
async def test_a_symbol_neither_its_name_nor_its_bars_can_place_is_treated_as_us(db: Session):
    """Decided 2026-12-28 and pinned here: a weekday-only series with an
    unknown five-letter name keeps the guard, and its US-holiday bars are
    refused, each said at WARNING. The other way round would store closed-day
    bars for a US share."""
    await _service([date(2026, 12, 24), CHRISTMAS, date(2026, 12, 28)]).ensure_history(
        db, "ZZUSD", required_from=date(2026, 12, 24), force=True)
    assert _days(db, "ZZUSD") == [date(2026, 12, 24), date(2026, 12, 28)]


@pytest.mark.asyncio
async def test_one_stray_weekend_row_does_not_switch_the_guard_off(db: Session):
    await _service([date(2026, 12, 24), CHRISTMAS, SATURDAY, date(2026, 12, 28)]).ensure_history(
        db, "AAPL", required_from=date(2026, 12, 24), force=True)
    assert _days(db, "AAPL") == [date(2026, 12, 24), date(2026, 12, 28)]


def test_which_names_are_on_the_us_calendar():
    for us in ("AAPL", "GOOGL", "BRK.B", "SPY", "^GSPC"):
        assert cal.is_us_listed(us), us
    for other in ("BTCUSD", "ETHUSD", "EURUSD", "USDJPY", "GCUSD", "BZUSD", "600519.SS"):
        assert not cal.is_us_listed(other), other
    assert cal.follows_us_calendar("ZZUSD", [date(2026, 12, 24)])
    assert not cal.follows_us_calendar("ZZUSD", [date(2026, 12, 5), date(2026, 12, 6), SATURDAY])
