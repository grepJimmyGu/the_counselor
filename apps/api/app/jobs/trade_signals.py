"""Signals turning against a trade (revamp B3, R23).

A reminder when two of the three signals weighted for the trade's horizon
lean against it: down for shares or a call, up for a put. Neutral is not
against. The signals are the app's (`app/services/technical_read.py`, checked
against the app's own arithmetic), so the reminder says what the user's
Price tab and trade screen show.

Once per turn:
  - The baseline is what the user saw when saving: the completed closes
    before the save plus that day's price at the save time when the session
    was open. If two or more were against then, nothing fires until a
    completed close shows fewer than two. If the price at the save time
    cannot be had, nothing fires until a completed close after the save
    shows fewer than two.
  - Once fired, it fires again only after a completed close later than the
    reminder shows fewer than two against, and then two or more again.
  - Re-arming reads completed closes only, so a reading hovering at the line
    through a session cannot send several in a day.
  - A completed close counts as after a moment when its 4 pm New York close
    is later than that moment.

Which prices:
  - Daily: `price_bars.adjusted_close` from six years back, the rows and the
    start the app reads through `GET /api/data/daily/{symbol}`. Topped up
    through `PriceDataService.ensure_last_close` (Alpha Vantage; at most one
    call per symbol per ten minutes, none once current), and loaded at most
    once per symbol per session day. Never used when behind: a symbol whose
    last close is older than the market's (SPY's) is skipped.
  - Today: the newest 5-minute close the monitor already read, appended as
    today's bar, as the app appends its live quote. Only when it is today's
    and the daily rows do not already have today. Otherwise the reading is
    on completed closes only, and the message names the close, not a time.

State lives in this process (the caches) and in `TradePlan.fired`; a deploy
empties the caches, which costs one reload per symbol.
"""
from __future__ import annotations

import logging
from dataclasses import dataclass, field
from datetime import date, datetime, time, timedelta, timezone
from typing import Dict, List, Optional, Tuple
from zoneinfo import ZoneInfo

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.models.intraday_bar import IntradayBar
from app.models.price_bar import PriceBar
from app.models.trade_plan import TradePlan
from app.services.price_data_service import last_completed_session
from app.services.technical_read import TITLES, WEIGHTED, Close, Read, Signal, technical_read

_log = logging.getLogger("livermore.trade_monitor")

ET = ZoneInfo("America/New_York")
KEY = "signals_against"
BENCHMARK = "SPY"
SESSION_OPEN = time(9, 30)
SESSION_CLOSE = time(16, 0)
YEARS = 6
# A behind series is looked at again after this long (the top-up itself
# asks the provider at most every ten minutes).
RELOAD_BEHIND = timedelta(minutes=10)
# How far the market's last close may sit before the expected session and
# still be current: a holiday plus a weekend.
MARKET_SLACK = timedelta(days=4)


def history_start(today: date) -> date:
    """Six years before `today`, as the app asks (`historyStart(years: 6)`;
    29 February falls back to the 28th)."""
    try:
        return today.replace(year=today.year - YEARS)
    except ValueError:
        return today.replace(year=today.year - YEARS, day=28)


def close_moment(day: date) -> datetime:
    """A session's 4 pm close, naive New York time."""
    return datetime.combine(day, SESSION_CLOSE)


def to_utc(moment_et: datetime) -> datetime:
    return moment_et.replace(tzinfo=ET).astimezone(timezone.utc)


def to_et(moment_utc: datetime) -> datetime:
    if moment_utc.tzinfo is None:
        moment_utc = moment_utc.replace(tzinfo=timezone.utc)
    return moment_utc.astimezone(ET).replace(tzinfo=None)


# ── daily closes, once per symbol per session day ────────────────────────────


@dataclass
class Series:
    symbol: str
    expected: date          # the last completed session when loaded
    start: date
    loaded_at: datetime     # UTC
    closes: List[Close]
    # Reads of completed closes, by close date: a completed close's read does
    # not change during the day.
    reads: Dict[date, Optional[Read]] = field(default_factory=dict)

    @property
    def last_date(self) -> Optional[date]:
        return self.closes[-1][0] if self.closes else None


# Plain dicts, no asyncio primitive (trap 22). Emptied by a deploy.
_series: Dict[str, Series] = {}
# Baseline against-count per trade: (trade id, created_at, horizon, side) →
# count at the save, or None when the price at the save could not be had.
_baselines: Dict[Tuple[str, datetime, str, bool], Optional[int]] = {}


def clear_caches() -> None:
    _series.clear()
    _baselines.clear()


async def load_series(db: Session, symbol: str, now_utc: datetime, prices) -> Series:
    """The symbol's completed closes, loaded at most once per session day
    (and again every ten minutes while behind)."""
    expected = last_completed_session(now_utc)
    start = history_start(now_utc.date())
    hit = _series.get(symbol)
    if hit is not None and hit.expected == expected and hit.start == start:
        current = hit.last_date is not None and hit.last_date >= expected
        if current or now_utc.replace(tzinfo=None) - hit.loaded_at < RELOAD_BEHIND:
            return hit
    await prices.ensure_last_close(db, symbol)  # never raises
    rows = db.execute(
        select(PriceBar.trading_date, PriceBar.adjusted_close)
        .where(PriceBar.symbol == symbol, PriceBar.trading_date >= start)
        .order_by(PriceBar.trading_date.asc())
    ).all()
    db.rollback()  # end the read transaction; nothing was written here
    series = Series(symbol=symbol, expected=expected, start=start,
                    loaded_at=now_utc.replace(tzinfo=None),
                    closes=[(d, float(c)) for d, c in rows if c is not None])
    _series[symbol] = series
    return series


def is_current(series: Series, market: Series) -> bool:
    """Whether the symbol's closes reach the market's last session, and the
    market's reach the expected one (within a holiday)."""
    if series.last_date is None or market.last_date is None:
        return False
    if market.last_date < market.expected - MARKET_SLACK:
        return False
    return series.last_date >= market.last_date


def read_through(series: Series, market: Series, day: date) -> Optional[Read]:
    """The read on the completed close of `day`, cached."""
    if day in series.reads:
        return series.reads[day]
    closes = [c for c in series.closes if c[0] <= day]
    read = technical_read(closes, market.closes)
    series.reads[day] = read
    return read


# ── against ──────────────────────────────────────────────────────────────────


def rises(trade: TradePlan) -> bool:
    return trade.instrument != "put"


def against(read: Optional[Read], horizon: str, rising: bool) -> Optional[List[Signal]]:
    """The weighted signals leaning against the trade, or None when the
    history cannot support all three."""
    if read is None:
        return None
    weighted = read.weighted(horizon)
    if len(weighted) < 3:
        return None
    wrong = "down" if rising else "up"
    return [s for s in weighted if s.lean == wrong]


# ── the decision ─────────────────────────────────────────────────────────────


@dataclass(frozen=True)
class Turn:
    against: List[Signal]
    # The 5-minute bar's label (naive New York) for a reading on today's
    # price; None for a reading on completed closes only.
    bar_time_et: Optional[datetime]
    as_of_close: Optional[date]
    # What `fired[KEY]["at"]` records: the bar's label or the close's 4 pm.
    at_et: datetime

    def details(self) -> List[Tuple[str, str]]:
        return [(TITLES[s.id], s.shown()) for s in self.against]


@dataclass(frozen=True)
class Today:
    """The newest 5-minute bar of a symbol, if it is today's."""
    bar_time_et: datetime
    close: float


def today_bar(bars: List[Tuple[datetime, float]], now_et: datetime) -> Optional[Today]:
    """The newest session bar from `bars` ((label, close), oldest first) if it
    is from today."""
    for label, close in reversed(bars):
        if SESSION_OPEN <= label.time() < SESSION_CLOSE:
            return Today(label, close) if label.date() == now_et.date() else None
    return None


def _price_at(db: Session, symbol: str, moment_et: datetime) -> Optional[float]:
    """The close of the last stored 5-minute bar of `moment_et`'s session at
    or before it."""
    row = db.execute(
        select(IntradayBar.close)
        .where(
            IntradayBar.symbol == symbol, IntradayBar.resolution == "5min",
            IntradayBar.bar_time >= datetime.combine(moment_et.date(), SESSION_OPEN),
            IntradayBar.bar_time <= moment_et,
        )
        .order_by(IntradayBar.bar_time.desc())
        .limit(1)
    ).scalar_one_or_none()
    return float(row) if row is not None else None


def baseline(db: Session, trade: TradePlan, series: Series, market: Series) -> Optional[int]:
    """How many were against at the save; None when unknown."""
    key = (trade.id, trade.created_at, trade.horizon, rises(trade))
    if key in _baselines:
        return _baselines[key]
    saved = to_et(trade.created_at)
    in_session = saved.weekday() < 5 and SESSION_OPEN <= saved.time() < SESSION_CLOSE
    before = [c for c in series.closes if close_moment(c[0]) <= saved]
    count: Optional[int] = None
    if in_session:
        price = _price_at(db, trade.symbol, saved)
        if price is not None and before and before[-1][0] < saved.date():
            spy_price = _price_at(db, BENCHMARK, saved)
            spy = [c for c in market.closes if close_moment(c[0]) <= saved]
            if spy_price is not None and spy and spy[-1][0] < saved.date():
                spy = spy + [(saved.date(), spy_price)]
            found = against(technical_read(before + [(saved.date(), price)], spy), trade.horizon, rises(trade))
            count = len(found) if found is not None else None
    elif before:
        found = against(read_through(series, market, before[-1][0]), trade.horizon, rises(trade))
        count = len(found) if found is not None else None
    _baselines[key] = count
    return count


def decide(
    db: Session, trade: TradePlan, series: Series, market: Series,
    today: Optional[Today], spy_today: Optional[Today],
) -> Optional[Turn]:
    """The turn to remind about now, if there is one."""
    rising = rises(trade)
    horizon = trade.horizon
    if horizon not in WEIGHTED:
        return None

    # Now: today's 5-minute price appended, or the last completed close.
    last = series.last_date
    if last is None:
        return None
    if today is not None and today.bar_time_et.date() > last:
        closes = series.closes + [(today.bar_time_et.date(), today.close)]
        spy = market.closes
        if spy_today is not None and market.last_date is not None and spy_today.bar_time_et.date() > market.last_date:
            spy = spy + [(spy_today.bar_time_et.date(), spy_today.close)]
        now_read = technical_read(closes, spy)
        now_at, bar_time, as_of = today.bar_time_et, today.bar_time_et, None
    else:
        now_read = read_through(series, market, last)
        now_at, bar_time, as_of = close_moment(last), None, last

    now_against = against(now_read, horizon, rising)
    if now_against is None:
        _log.debug("trade monitor: %s %s has fewer than three %s-term signals", trade.id, trade.symbol, horizon)
        return None
    if len(now_against) < 2:
        return None

    saved = to_et(trade.created_at)
    if now_at <= saved:
        return None  # the reading now is the one the user saw when saving

    fired = (trade.fired or {}).get(KEY)
    since = saved
    if isinstance(fired, dict) and fired.get("at"):
        since = max(saved, to_et(datetime.fromisoformat(fired["at"])))
    else:
        at_save = baseline(db, trade, series, market)
        if at_save is not None and at_save < 2:
            return Turn(now_against, bar_time, as_of, now_at)

    # Armed again by a completed close after `since`, before now, with fewer
    # than two against. Newest first: the most recent re-arm is found soonest.
    for day, _ in reversed(series.closes):
        moment = close_moment(day)
        if moment >= now_at:
            continue
        if moment <= since:
            break
        found = against(read_through(series, market, day), horizon, rising)
        if found is not None and len(found) < 2:
            return Turn(now_against, bar_time, as_of, now_at)
    return None
