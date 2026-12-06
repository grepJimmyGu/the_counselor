"""Revamp B3 — R23: a reminder when two of the three weighted signals lean
against a trade, once per turn.

The prices are made up so the short-term three are easy to read: a flat 100
(± 0.30 a day) reads neutral on all three; a day at 97 puts the price against
the 20-day average and the five-day move both down (2 of 3 against a rise);
103 puts both up (2 of 3 against a put); a last close of 98.5 puts only the
20-day average down (1 of 3). Each test checks its own setup with the port.

Cases (the reviewer's go-ahead):
  1. fires on a turn;  2. silent when already against at the save;
  3. silent while it stays against, across runs and days;  4. fires again
  after a re-arming close;  5. the put direction;  6. fewer than three
  weighted signals: silent;  7. daily closes behind: skipped;  8. switch off:
  no calls;  + one against at yesterday's close and two at the save: no
  reminder on the next run;  + today's bar only when it is today's and not
  already in the daily rows (both ways);  + the price at the save cannot be
  had: silent until a close;  + PATCH does not clear it.
"""
from __future__ import annotations

import asyncio
import logging
import uuid
from datetime import date, datetime, timedelta, timezone
from types import SimpleNamespace
from typing import List, Optional, Sequence, Tuple

import pandas as pd
import pytest
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.api.routes import trade_plans as routes
from app.jobs import trade_monitor_job as job
from app.jobs import trade_signals as signals
from app.models.intraday_bar import IntradayBar
from app.models.notification_banner import NotificationBannerEntry
from app.models.price_bar import PriceBar
from app.models.trade_plan import TradePlan
from app.schemas.trade_plans import TradePlanUpdate
from app.services.technical_read import technical_read

FRI, MON, TUE = date(2026, 12, 4), date(2026, 12, 7), date(2026, 12, 8)
SUNDAY_SAVE = datetime(2026, 12, 6, 17, 0)  # naive UTC: a Sunday, outside the session


def at(day: date, h: int, m: int) -> datetime:
    """A New York moment as the aware UTC `now` a run takes."""
    return signals.to_utc(datetime(day.year, day.month, day.day, h, m))


def sessions(end: date, n: int) -> List[date]:
    out, d = [], end
    while len(out) < n:
        if d.weekday() < 5:
            out.append(d)
        d -= timedelta(days=1)
    return out[::-1]


def flat(end: date = FRI, n: int = 300) -> List[Tuple[date, float]]:
    return [(d, 100 + (0.3 if i % 2 else -0.3)) for i, d in enumerate(sessions(end, n))]


def market(end: date = FRI, n: int = 300) -> List[Tuple[date, float]]:
    return [(d, 400.0) for d in sessions(end, n)]


def short_against(closes: Sequence[Tuple[date, float]], rising: bool = True) -> int:
    found = signals.against(technical_read(closes, market(closes[-1][0])), "short", rising)
    assert found is not None
    return len(found)


def put_daily(db: Session, symbol: str, closes: Sequence[Tuple[date, float]]) -> None:
    db.query(PriceBar).filter(PriceBar.symbol == symbol).delete()
    for d, c in closes:
        db.add(PriceBar(symbol=symbol, trading_date=d, open=c, high=c, low=c, close=c, adjusted_close=c,
                        volume=1_000_000, dividend_amount=0.0, split_coefficient=1.0,
                        source="test", fetched_at=datetime(2026, 12, 1)))
    db.commit()


def put_intraday(db: Session, symbol: str, bar_time_et: datetime, close: float) -> None:
    db.add(IntradayBar(symbol=symbol, resolution="5min", bar_time=bar_time_et,
                       open=close, high=close, low=close, close=close, volume=1000))
    db.commit()


class Bars:
    """IntradayBarService stand-in: 5-minute bars per symbol (label in New
    York time, price), calls recorded."""

    def __init__(self, bars: Optional[dict] = None) -> None:
        self.bars = bars or {}
        self.calls: List[str] = []

    async def get_bars(self, db, symbol, resolution, start, end):
        self.calls.append(symbol)
        rows = [(t, p) for t, p in self.bars.get(symbol, []) if t <= end]
        if not rows:
            return pd.DataFrame()
        return pd.DataFrame([{"bar_time": t, "open": p, "high": p, "low": p, "close": p, "volume": 1}
                             for t, p in rows]).set_index("bar_time")


class Prices:
    """PriceDataService stand-in: the daily top-up, recorded. `then` adds
    rows when called, as a real top-up would."""

    def __init__(self, then=None) -> None:
        self.calls: List[str] = []
        self.then = then

    async def ensure_last_close(self, db, symbol):
        self.calls.append(symbol)
        if self.then:
            self.then(db, symbol)


@pytest.fixture
def switch(monkeypatch):
    state = SimpleNamespace(trade_monitor_enabled=True, trade_monitor_max_symbols=60)
    monkeypatch.setattr(job, "get_settings", lambda: state)
    job._last_checked.clear()
    signals.clear_caches()
    yield state
    job._last_checked.clear()
    signals.clear_caches()


@pytest.fixture
def emails(monkeypatch):
    sent: List[dict] = []

    def fake_send(db, user, *, template, subject, html, text, category="marketing"):
        sent.append({"subject": subject, "text": text})
        return True

    monkeypatch.setattr("app.services.email_service.send_email", fake_send)
    return sent


def trade(db: Session, user, **kw) -> TradePlan:
    cols = dict(id=str(uuid.uuid4()), user_id=user.id, symbol="NVDA", instrument="shares",
                entry=101.0, give_up=80.0, target=130.0, risk_percent=1.0, quantity=10,
                horizon="short", option=None, price_at_save=100.0, state="watching",
                fired={}, created_at=SUNDAY_SAVE, updated_at=SUNDAY_SAVE)
    cols.update(kw)
    row = TradePlan(**cols)
    db.add(row)
    db.commit()
    return row


def run(db, bars, now, prices=None) -> dict:
    return asyncio.run(job.run_trade_monitor(db=db, bar_service=bars, prices=prices or Prices(), now_utc=now))


def signal_notices(db: Session) -> List[NotificationBannerEntry]:
    rows = db.execute(select(NotificationBannerEntry).order_by(NotificationBannerEntry.id)).scalars().all()
    return [r for r in rows if "signals lean against" in r.title]


def mon(h: int, m: int) -> datetime:
    return datetime(2026, 12, 7, h, m)


def tue(h: int, m: int) -> datetime:
    return datetime(2026, 12, 8, h, m)


@pytest.fixture
def flat_week(db: Session):
    """NVDA flat to Friday's close (0 of 3 against), SPY flat."""
    put_daily(db, "NVDA", flat())
    put_daily(db, "SPY", market())
    assert short_against(flat()) == 0
    return db


# ── 1. a turn ────────────────────────────────────────────────────────────────


def test_a_turn_against_sends_one_reminder_naming_the_two_signals(flat_week, make_user, switch, emails) -> None:
    db = flat_week
    user = make_user(email="r23-turn@test.com")
    t = trade(db, user)
    assert short_against(flat() + [(MON, 97.0)]) == 2

    stats = run(db, Bars({"NVDA": [(mon(10, 30), 99.8), (mon(10, 35), 97.0)]}), at(MON, 10, 55))
    assert stats["signals_fired"] == 1
    [notice] = signal_notices(db)
    assert notice.title == "NVDA: 2 of 3 short-term signals lean against your trade, around 10:35 ET on Dec 7"
    assert (notice.source_kind, notice.level) == ("trade", "changed")
    assert notice.body.startswith("Price against the 20-day average: -2.9%; Five-day move: -3.3%. Your plan:")
    assert "about 15 minutes delayed. Livermore has placed nothing." in notice.body
    assert [e["subject"] for e in emails] == [notice.title]
    db.refresh(t)
    assert t.fired["signals_against"]["at"] == "2026-12-07T15:35:00+00:00"
    assert t.state == "watching"


# ── 3. silent while it stays against ─────────────────────────────────────────


def test_silent_while_it_stays_against_across_runs_and_days(flat_week, make_user, switch, emails) -> None:
    db = flat_week
    trade(db, make_user(email="r23-stays@test.com"))
    bars = Bars({"NVDA": [(mon(10, 35), 97.0)]})
    assert run(db, bars, at(MON, 10, 55))["signals_fired"] == 1
    assert run(db, bars, at(MON, 11, 0))["signals_fired"] == 0

    # Monday closes at 97 (still 2 of 3 against); Tuesday trades lower.
    put_daily(db, "NVDA", flat() + [(MON, 97.0)])
    put_daily(db, "SPY", market(MON))
    assert short_against(flat() + [(MON, 97.0)]) == 2
    bars.bars["NVDA"].append((tue(10, 35), 96.5))
    assert run(db, bars, at(TUE, 10, 55))["signals_fired"] == 0
    assert len(signal_notices(db)) == 1


# ── 4. again after a re-arming close ─────────────────────────────────────────


def test_it_fires_again_after_a_close_with_fewer_than_two_against(flat_week, make_user, switch, emails) -> None:
    db = flat_week
    t = trade(db, make_user(email="r23-rearm@test.com"))
    bars = Bars({"NVDA": [(mon(10, 35), 97.0)]})
    assert run(db, bars, at(MON, 10, 55))["signals_fired"] == 1

    # Monday recovers to close at 100 (0 of 3): re-armed. Tuesday falls again.
    put_daily(db, "NVDA", flat() + [(MON, 100.0)])
    put_daily(db, "SPY", market(MON))
    assert short_against(flat() + [(MON, 100.0)]) == 0
    bars.bars["NVDA"].append((tue(10, 35), 97.0))
    assert run(db, bars, at(TUE, 10, 55))["signals_fired"] == 1
    assert len(signal_notices(db)) == 2
    db.refresh(t)
    assert t.fired["signals_against"]["at"] == "2026-12-08T15:35:00+00:00"


# ── 2. already against at the save ───────────────────────────────────────────


def test_a_trade_saved_while_already_against_stays_silent_until_a_close(flat_week, make_user, switch, emails) -> None:
    db = flat_week
    put_daily(db, "NVDA", flat()[:-1] + [(FRI, 97.0)])
    assert short_against(flat()[:-1] + [(FRI, 97.0)]) == 2
    trade(db, make_user(email="r23-already@test.com"))  # saved Sunday, on Friday's 2 of 3
    assert run(db, Bars({"NVDA": [(mon(10, 35), 96.5)]}), at(MON, 10, 55))["signals_fired"] == 0


def test_one_against_at_yesterdays_close_and_two_at_the_save_sends_nothing_on_the_next_run(
    flat_week, make_user, switch, emails,
) -> None:
    """The reviewer's case: the trade screen showed 2 of 3 against when the
    user saved at 10:02, though Friday's close had only one."""
    db = flat_week
    friday = flat()[:-1] + [(FRI, 98.5)]
    put_daily(db, "NVDA", friday)
    assert short_against(friday) == 1
    assert short_against(friday + [(MON, 97.0)]) == 2
    put_intraday(db, "NVDA", mon(10, 0), 97.0)  # the price the user saw
    trade(db, make_user(email="r23-save@test.com"), created_at=datetime(2026, 12, 7, 15, 2))  # 10:02 ET

    bars = Bars({"NVDA": [(mon(10, 0), 97.0), (mon(10, 5), 97.0)]})
    assert run(db, bars, at(MON, 10, 10))["signals_fired"] == 0
    assert run(db, bars, at(MON, 10, 15))["signals_fired"] == 0
    assert signal_notices(db) == []


def test_without_the_price_at_the_save_it_waits_for_a_close(flat_week, make_user, switch, emails) -> None:
    db = flat_week
    trade(db, make_user(email="r23-noprice@test.com"), created_at=datetime(2026, 12, 7, 15, 2))  # 10:02 ET
    bars = Bars({"NVDA": [(mon(10, 35), 97.0)]})
    # Friday's close was 0 of 3, but what the user saw at 10:02 is unknown.
    assert run(db, bars, at(MON, 10, 55))["signals_fired"] == 0

    put_daily(db, "NVDA", flat() + [(MON, 100.0)])
    put_daily(db, "SPY", market(MON))
    bars.bars["NVDA"].append((tue(10, 35), 97.0))
    assert run(db, bars, at(TUE, 10, 55))["signals_fired"] == 1


# ── 5. a put ─────────────────────────────────────────────────────────────────


def test_a_put_is_against_when_the_signals_lean_up(flat_week, make_user, switch, emails) -> None:
    db = flat_week
    user = make_user(email="r23-put@test.com")
    put = {"kind": "put", "strike": 95.0, "premium": 3.0, "expiration": "2027-01-15",
           "contract_id": "NVDA270115P00095000", "is_estimate": True}
    trade(db, user, instrument="put", option=put, entry=99.0, give_up=105.0, target=90.0)
    assert short_against(flat() + [(MON, 97.0)], rising=False) == 0
    assert run(db, Bars({"NVDA": [(mon(10, 35), 97.0)]}), at(MON, 10, 55))["signals_fired"] == 0

    signals.clear_caches()
    job._last_checked.clear()
    assert short_against(flat() + [(MON, 103.0)], rising=False) == 2
    assert run(db, Bars({"NVDA": [(mon(10, 40), 103.0)]}), at(MON, 11, 0))["signals_fired"] == 1
    assert signal_notices(db)[0].body.startswith("Price against the 20-day average: +2.8%; Five-day move: +2.7%.")


# ── 6. fewer than three ──────────────────────────────────────────────────────


def test_silent_when_the_horizon_cannot_have_all_three(db: Session, make_user, switch, emails, caplog) -> None:
    put_daily(db, "NVDA", flat(n=150))  # no 200-day average, so no trend200 or cross
    put_daily(db, "SPY", market())
    trade(db, make_user(email="r23-three@test.com"), horizon="long")
    with caplog.at_level(logging.INFO, logger="livermore.trade_monitor"):
        stats = run(db, Bars({"NVDA": [(mon(10, 35), 80.0)], "SPY": [(mon(10, 35), 400.0)]}), at(MON, 10, 55))
    assert stats["signals_fired"] == 0 and stats["errors"] == 0
    assert not any("fewer than three" in r.message for r in caplog.records if r.levelno >= logging.INFO)


# ── 7. behind ────────────────────────────────────────────────────────────────


def test_daily_closes_behind_the_market_are_never_used(db: Session, make_user, switch, emails) -> None:
    put_daily(db, "NVDA", flat(end=date(2026, 12, 3)))  # Thursday's; the market has Friday
    put_daily(db, "SPY", market())
    trade(db, make_user(email="r23-behind@test.com"))
    prices = Prices()
    stats = run(db, Bars({"NVDA": [(mon(10, 35), 90.0)]}), at(MON, 10, 55), prices)
    assert stats["signals_skipped_behind"] == 1 and stats["signals_fired"] == 0
    assert set(prices.calls) == {"SPY", "NVDA"}  # the top-up was asked for


# ── 8. off ───────────────────────────────────────────────────────────────────


def test_switched_off_nothing_is_read_or_topped_up(flat_week, make_user, switch, emails) -> None:
    switch.trade_monitor_enabled = False
    trade(flat_week, make_user(email="r23-off@test.com"))
    bars, prices = Bars({"NVDA": [(mon(10, 35), 97.0)]}), Prices()
    assert run(flat_week, bars, at(MON, 10, 55), prices)["enabled"] is False
    assert bars.calls == [] and prices.calls == [] and signal_notices(flat_week) == []


# ── today's bar ──────────────────────────────────────────────────────────────


def test_after_the_close_todays_daily_row_is_used_and_no_bar_is_added_twice(
    flat_week, make_user, switch, emails,
) -> None:
    db = flat_week
    trade(db, make_user(email="r23-closed@test.com"))
    put_daily(db, "NVDA", flat() + [(MON, 97.0)])  # the top-up brought Monday's close
    put_daily(db, "SPY", market(MON))
    # The newest 5-minute bar says 96; the close says 97. The close is used.
    run(db, Bars({"NVDA": [(mon(15, 55), 96.0)]}), at(MON, 16, 20))
    [notice] = signal_notices(db)
    assert notice.title == "NVDA: 2 of 3 short-term signals lean against your trade, as of the close on Dec 7"
    read = technical_read(flat() + [(MON, 97.0)], market(MON))
    assert f"Five-day move: {read.signal('move5').shown()}" in notice.body
    assert "Prices are as of that close." in notice.body


def test_a_newest_bar_from_an_earlier_day_is_not_today(db: Session, make_user, switch, emails) -> None:
    """Monday morning, and the provider's newest bar is still Friday's: the
    reading is Friday's close, and no time is claimed for it."""
    put_daily(db, "NVDA", flat()[:-1] + [(FRI, 97.0)])
    put_daily(db, "SPY", market())
    put_intraday(db, "NVDA", datetime(2026, 12, 4, 10, 55), 100.0)
    t = trade(db, make_user(email="r23-late@test.com"), created_at=datetime(2026, 12, 4, 16, 0))  # Fri 11:00 ET
    assert short_against(flat()[:-1] + [(datetime(2026, 12, 4).date(), 100.0)]) == 0  # what the user saw

    run(db, Bars({"NVDA": [(datetime(2026, 12, 4, 15, 55), 97.0)]}), at(MON, 10, 55))
    [notice] = signal_notices(db)
    assert notice.title.endswith("as of the close on Dec 4")
    db.refresh(t)
    assert t.fired["signals_against"]["at"] == "2026-12-04T21:00:00+00:00"


# ── the record ───────────────────────────────────────────────────────────────


def test_moving_a_price_does_not_clear_the_signals_reminder(flat_week, make_user, switch, emails) -> None:
    db = flat_week
    user = make_user(email="r23-patch@test.com")
    t = trade(db, user)
    run(db, Bars({"NVDA": [(mon(10, 35), 97.0)]}), at(MON, 10, 55))
    routes.update_trade(t.id, TradePlanUpdate(entry=102.0, target=131.0), user=user, db=db)
    db.refresh(t)
    assert set(t.fired["signals_against"]) == {"at", "sent"}


def test_the_daily_closes_are_loaded_once_per_session_day(flat_week, make_user, switch, emails) -> None:
    trade(flat_week, make_user(email="r23-cache@test.com"))
    prices = Prices()
    bars = Bars({"NVDA": [(mon(10, 35), 99.9)]})
    for minute in (35, 40, 45):
        run(flat_week, bars, at(MON, 10, minute), prices)
    assert prices.calls == ["SPY", "NVDA"]


# ── the B2 note: failures cannot starve the rest ─────────────────────────────


def test_symbols_that_keep_failing_cannot_starve_the_others(db: Session, make_user, switch, emails) -> None:
    switch.trade_monitor_max_symbols = 2
    user = make_user(email="r23-starve@test.com")
    for symbol in ("AAA", "BBB", "CCC"):
        trade(db, user, symbol=symbol)

    class Failing(Bars):
        async def get_bars(self, db, symbol, resolution, start, end):
            self.calls.append(symbol)
            if symbol in ("AAA", "BBB"):
                raise RuntimeError("provider down")
            return pd.DataFrame()

    bars = Failing()
    run(db, bars, at(MON, 10, 35))
    assert bars.calls == ["AAA", "BBB"]
    bars.calls.clear()
    run(db, bars, at(MON, 10, 40))
    assert bars.calls[0] == "CCC"
