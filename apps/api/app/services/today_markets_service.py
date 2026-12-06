"""Market today (revamp E1): one catalogue entry's series for a range.

Ranges and where each starts (R28: change = last ÷ first − 1, on the card's
own instrument):

    1D   the latest session in 5-minute bars; first = the official previous close
    1W   the latest five sessions in 30-minute bars; first = the close before them.
         When intraday prices can't be had, the five sessions' daily closes,
         labelled as daily closes.
    1M 3M 6M 1Y 5Y 10Y
         stored daily closes; first = the last stored close on or before the
         same calendar date that many months before the end
    YTD  first = the last stored close of the previous year

The last value is the latest price: the live quote when it is from a session
after the last stored close (daily ranges) or from the session shown
(intraday), flagged `last_is_live`; otherwise the last stored close. The live
value is never written anywhere.

Basis (R29), stated once in `basis_text`:
    index  the index level at each close (an index level has no dividends)
    fund   the close as traded, adjusted for splits only, from the stored
           `close` and `split_coefficient`; dividends are not added back.
           So the chart's last point is the price on the card, and a fund's
           1Y move is measured as an index's is.

R30: a range the stored history does not reach is `covered: false`, with
`history_starts` and no points. Nothing is shortened silently.

Nothing here writes, and nothing calls `ensure_history`: the series is what
is stored. The provider is asked only for intraday bars and the live quote.
"""
from __future__ import annotations

import calendar
from dataclasses import dataclass, field
from datetime import date, datetime, timedelta, timezone
from typing import Dict, Iterable, List, Optional, Sequence, Tuple
from zoneinfo import ZoneInfo

from sqlalchemy import func, select
from sqlalchemy.orm import Session

from app.core.concurrency import TTLCache
from app.data.today_markets import FUND, INDEX, Entry
from app.models.price_bar import PriceBar

ET = ZoneInfo("America/New_York")

INTRADAY = ("1D", "1W")
DAILY_MONTHS = {"1M": 1, "3M": 3, "6M": 6, "1Y": 12, "5Y": 60, "10Y": 120}
RANGES = ("1D", "1W", "1M", "3M", "6M", "YTD", "1Y", "5Y", "10Y")
DAILY = tuple(r for r in RANGES if r not in INTRADAY)

BASIS = {
    INDEX: ("index_level", "Index level at each close."),
    FUND: ("split_adjusted_close",
           "Closing prices as traded, adjusted for splits. Dividends are not included."),
}

# A fund moving more than this in one session, with no split recorded, is
# more likely a missing split than a real move; it is said, not hidden.
JUMP_GUARD = 0.40

# Stored closes change at most once a day; the live point is added per request
# from the shared quote cache (30 s).
STORED_TTL_SECONDS = 300.0
_stored: TTLCache = TTLCache(ttl=STORED_TTL_SECONDS, max_entries=128)

# The market's own calendar for counting missing sessions: ^GSPC's stored
# dates are refreshed daily (no holiday table exists in this codebase).
CALENDAR_SYMBOL = "^GSPC"


@dataclass(frozen=True)
class Close:
    day: date
    value: float        # on the entry's basis
    split: float = 1.0  # the split recorded on this day (1.0 when none)


@dataclass(frozen=True)
class Live:
    price: float
    at: datetime        # the quote's own time, UTC
    session: date       # the New York date of that trade


@dataclass
class Point:
    t: str              # a New York trading date (daily) or a UTC time (intraday)
    v: float


@dataclass
class Series:
    id: str
    symbol: str
    range: str
    covered: bool
    basis: str
    basis_text: str
    history_starts: Optional[date] = None
    interval: Optional[str] = None          # 5min | 30min | 1d
    points: List[Point] = field(default_factory=list)
    first: Optional[Point] = None
    first_label: Optional[str] = None
    last: Optional[Point] = None
    last_is_live: bool = False
    last_at: Optional[datetime] = None      # the live quote's time, when last is live
    change_pct: Optional[float] = None
    through: Optional[date] = None          # the last stored close used
    as_of: Optional[datetime] = None
    warnings: List[str] = field(default_factory=list)
    reason: Optional[str] = None


# ── stored closes ────────────────────────────────────────────────────────────


def split_adjusted(rows: Sequence[Tuple[date, float, float]]) -> List[Close]:
    """(date, close, split_coefficient) oldest first → closes on today's share
    basis. A split recorded on day d (AV puts the ratio on the first
    post-split day) divides every earlier close by it."""
    out: List[Close] = []
    factor = 1.0
    for day, close, split in reversed(rows):
        split = float(split) if split and split > 0 else 1.0
        # Rounded to 6 decimals: below any price's precision, and it keeps a
        # 10Y series (~2,500 points) small on the wire (R38).
        out.append(Close(day=day, value=round(float(close) / factor, 6), split=split))
        factor *= split
    out.reverse()
    return out


def load_closes(db: Session, symbol: str) -> List[Close]:
    """Every stored close of `symbol`, oldest first, on its basis. Read once
    per five minutes per symbol; a long-listed fund has about 6,800."""
    key = ("closes", symbol)
    cached = _stored.peek(key)
    if cached is not None:
        return cached
    rows = db.execute(
        select(PriceBar.trading_date, PriceBar.close, PriceBar.split_coefficient)
        .where(PriceBar.symbol == symbol)
        .order_by(PriceBar.trading_date.asc())
    ).all()
    closes = split_adjusted([(r[0], r[1], r[2]) for r in rows])
    _stored.put(key, closes)
    return closes


def stored_spans(db: Session, symbols: Iterable[str]) -> Dict[str, Tuple[date, date]]:
    """(first, last) stored date per symbol, for those with any."""
    rows = db.execute(
        select(PriceBar.symbol, func.min(PriceBar.trading_date), func.max(PriceBar.trading_date))
        .where(PriceBar.symbol.in_(list(symbols)))
        .group_by(PriceBar.symbol)
    ).all()
    return {r[0]: (r[1], r[2]) for r in rows}


def last_on_or_before(db: Session, symbols: Iterable[str], day: date) -> Dict[str, date]:
    """Each symbol's last stored date on or before `day`: one grouped query."""
    rows = db.execute(
        select(PriceBar.symbol, func.max(PriceBar.trading_date))
        .where(PriceBar.symbol.in_(list(symbols)), PriceBar.trading_date <= day)
        .group_by(PriceBar.symbol)
    ).all()
    return {r[0]: r[1] for r in rows}


@dataclass(frozen=True)
class MarketDays:
    """The market's sessions as far as they are known: ^GSPC's stored dates
    between its first and last, weekdays outside them (no holiday table
    exists in this codebase)."""
    days: frozenset = frozenset()
    first: Optional[date] = None
    last: Optional[date] = None

    def is_session(self, day: date) -> bool:
        if self.first is not None and self.first <= day <= self.last:
            return day in self.days
        return day.weekday() < 5

    def count(self, after: date, upto: date) -> int:
        """Sessions d with after < d <= upto."""
        n, day = 0, after + timedelta(days=1)
        while day <= upto:
            n += self.is_session(day)
            day += timedelta(days=1)
        return n


def market_days(db: Session) -> MarketDays:
    key = ("market_days",)
    cached = _stored.peek(key)
    if cached is not None:
        return cached
    rows = [r[0] for r in db.execute(
        select(PriceBar.trading_date).where(PriceBar.symbol == CALENDAR_SYMBOL)).all()]
    found = MarketDays(days=frozenset(rows), first=min(rows), last=max(rows)) if rows else MarketDays()
    _stored.put(key, found)
    return found


# ── where a range starts ─────────────────────────────────────────────────────


def months_before(day: date, months: int) -> date:
    """The same calendar date `months` earlier, or the month's last day when
    it has no such date (Mar 31 − 1M = Feb 28)."""
    year, month0 = divmod(day.year * 12 + (day.month - 1) - months, 12)
    month = month0 + 1
    return date(year, month, min(day.day, calendar.monthrange(year, month)[1]))


def anchor(range_key: str, end: date) -> date:
    """The date a daily range's first value is read on or before."""
    if range_key == "YTD":
        return date(end.year - 1, 12, 31)
    return months_before(end, DAILY_MONTHS[range_key])


# A daily range is offered only when its stored closes are close enough to be
# what its label says (R28, R30):
#   - the first value is at most 5 sessions before the range's start (a run
#     of holidays is the reason for 5);
#   - the last stored close is at most 3 sessions behind the latest session;
#   - a run of more than 5 sessions with no stored close inside the range is
#     said, not hidden.
START_SLACK_SESSIONS = 5
END_LAG_SESSIONS = 3
GAP_SESSIONS = 5


def coverage(range_key: str, first_stored: Optional[date], at_or_before: Optional[date],
             through: Optional[date], latest_session: date, end: date, days: MarketDays) -> Optional[str]:
    """None when the range can be drawn, else the reason it can't.
    `at_or_before`: the last stored date on or before the range's start."""
    if through is None:
        return "No daily prices are stored for this yet."
    if days.count(through, latest_session) > END_LAG_SESSIONS:
        return f"Stored daily prices stop on {_fmt(through)}."
    start_on = anchor(range_key, end)
    if at_or_before is None:
        return f"Stored daily prices start on {_fmt(first_stored)}, after this range begins."
    if days.count(at_or_before, start_on) > START_SLACK_SESSIONS:
        return "Stored daily prices have a gap where this range begins."
    return None


def missing_sessions(through: date, live_session: date, days: MarketDays) -> int:
    """Sessions strictly between the last stored close and the live quote's."""
    return days.count(through, live_session - timedelta(days=1))


def _gaps(closes: Sequence[Close], days: MarketDays) -> List[str]:
    out: List[str] = []
    for prev, cur in zip(closes, closes[1:]):
        missing = days.count(prev.day, cur.day - timedelta(days=1))
        if missing > GAP_SESSIONS:
            out.append(f"No stored closes for {missing} sessions between {_fmt(prev.day)} and "
                       f"{_fmt(cur.day)}; the line joins across them.")
    return out


def _jumps(closes: Sequence[Close]) -> List[str]:
    out: List[str] = []
    for prev, cur in zip(closes, closes[1:]):
        if prev.value > 0 and cur.split == 1.0:
            move = cur.value / prev.value - 1
            if abs(move) > JUMP_GUARD:
                out.append(
                    f"{cur.day.isoformat()}: a one-day move of {move:+.1%} with no split recorded. "
                    "It may be a split the stored prices are missing."
                )
    return out


def _fmt(day: date) -> str:
    return f"{day:%b} {day.day}, {day.year}"


# ── daily ranges ─────────────────────────────────────────────────────────────


def daily_series(
    entry: Entry, range_key: str, closes: Sequence[Close], live: Optional[Live],
    days: MarketDays, latest_session: date, now: datetime,
) -> Series:
    """`latest_session`: the live quote's session, or the last completed one
    when there is no quote."""
    basis, text = BASIS[entry.kind]
    out = Series(id=entry.id, symbol=entry.symbol, range=range_key, covered=False,
                 basis=basis, basis_text=text, interval="1d", as_of=now)
    if not closes:
        out.reason = "No daily prices are stored for this yet."
        return out
    out.history_starts = closes[0].day
    through = closes[-1].day
    out.through = through
    use_live = live is not None and live.session > through
    end = live.session if use_live else through
    before = [c for c in closes if c.day <= anchor(range_key, end)]
    newest = max(live.session, latest_session) if live is not None else latest_session
    out.reason = coverage(range_key, closes[0].day, before[-1].day if before else None, through,
                          newest, end, days)
    if out.reason:
        return out
    first = before[-1]
    shown = [c for c in closes if c.day >= first.day]
    out.covered = True
    out.points = [Point(t=c.day.isoformat(), v=c.value) for c in shown]
    out.first = Point(t=first.day.isoformat(), v=first.value)
    out.first_label = ("Last close of " + str(end.year - 1)) if range_key == "YTD" else f"Close on {_fmt(first.day)}"
    out.warnings.extend(_gaps(shown, days))
    if use_live:
        out.last = Point(t=live.session.isoformat(), v=live.price)
        out.last_is_live, out.last_at = True, live.at
        out.points.append(out.last)
        _say_lag(out, through, live.session, days)
    else:
        out.last = Point(t=through.isoformat(), v=closes[-1].value)
        if live is None and through < latest_session:
            _say_lag(out, through, latest_session + timedelta(days=1), days)
    out.change_pct = out.last.v / out.first.v - 1 if out.first.v else None
    if entry.kind == FUND:
        out.warnings.extend(_jumps(shown))
    return out


def _say_lag(out: Series, through: date, next_shown: date, days: MarketDays) -> None:
    """Sessions after the last stored close and before `next_shown` (the live
    quote's session, or the day after the latest completed one)."""
    gap = missing_sessions(through, next_shown, days)
    if not gap:
        return
    sessions = f"{gap} session{'s' if gap > 1 else ''} after {_fmt(through)} {'have' if gap > 1 else 'has'}"
    if out.last_is_live:
        out.warnings.append(f"{sessions} no stored close; the line joins across them to the latest price.")
    else:
        out.warnings.append(f"{sessions} no stored close, and the latest price isn't available.")


def weekly_from_daily(entry: Entry, closes: Sequence[Close], live: Optional[Live], days: MarketDays,
                      latest_session: date, now: datetime, why: str) -> Series:
    """1W when no intraday prices can be had: the last five stored sessions'
    closes, measured from the close before them, said as daily closes. The
    same rules as the daily ranges: not drawn from a series that stops more
    than 3 sessions ago or has a hole in the week."""
    basis, text = BASIS[entry.kind]
    out = Series(id=entry.id, symbol=entry.symbol, range="1W", covered=False, basis=basis,
                 basis_text=text, interval="1d", as_of=now)
    out.history_starts = closes[0].day if closes else None
    if len(closes) < 6:
        out.reason = f"{why} Not enough stored daily prices to draw the week from daily closes."
        return out
    through = closes[-1].day
    newest = max(live.session, latest_session) if live is not None else latest_session
    if days.count(through, newest) > END_LAG_SESSIONS:
        out.reason = f"{why} Stored daily prices stop on {_fmt(through)}."
        return out
    use_live = live is not None and live.session > through
    tail = list(closes[-5:]) if use_live else list(closes[-6:])
    if _gaps(tail, days):
        out.reason = f"{why} Stored daily prices have a gap in the last week."
        return out
    first = tail[0]
    out.covered, out.through = True, through
    out.points = [Point(t=c.day.isoformat(), v=c.value) for c in tail]
    out.first = Point(t=first.day.isoformat(), v=first.value)
    out.first_label = f"Close on {_fmt(first.day)}"
    out.warnings.append(f"{why} Drawn from daily closes instead.")
    if use_live:
        out.last = Point(t=live.session.isoformat(), v=live.price)
        out.last_is_live, out.last_at = True, live.at
        out.points.append(out.last)
        _say_lag(out, through, live.session, days)
    else:
        out.last = out.points[-1]
    out.change_pct = out.last.v / out.first.v - 1
    return out


# ── intraday ranges ──────────────────────────────────────────────────────────


def intraday_series(entry: Entry, range_key: str, chart, live: Optional[Live], now: datetime) -> Series:
    """From an `IntradayChart`: the bars' closes, first = the close the first
    session shown is measured from, last = the live quote when it is from the
    newest session shown."""
    basis, text = BASIS[entry.kind]
    out = Series(id=entry.id, symbol=entry.symbol, range=range_key, covered=False, basis=basis,
                 basis_text=text, interval=f"{chart.interval_minutes}min", as_of=now)
    if chart.previous_close is None or not chart.sessions:
        out.reason = "The close this range is measured from isn't available right now."
        return out
    out.covered = True
    out.points = [Point(t=b.time.isoformat(), v=b.close) for s in chart.sessions for b in s.bars]
    out.first = Point(t=chart.previous_close_date.isoformat(), v=chart.previous_close)
    out.first_label = (f"Previous close, {_fmt(chart.previous_close_date)}" if range_key == "1D"
                       else f"Close on {_fmt(chart.previous_close_date)}")
    newest = chart.sessions[-1]
    if live is not None and live.session == newest.date:
        out.last = Point(t=live.at.isoformat(), v=live.price)
        out.last_is_live, out.last_at = True, live.at
    elif newest.close is not None:
        out.last = Point(t=newest.date.isoformat(), v=newest.close)
    else:
        out.last = out.points[-1]
    out.change_pct = out.last.v / out.first.v - 1 if out.first.v else None
    if chart.previous_close_source == "last_bar":
        out.warnings.append("The exchange's close wasn't available; the session's last bar stands in.")
    return out


def live_of(quote) -> Optional[Live]:
    """A quote from the shared cache, when it has a price and its own time."""
    price = getattr(quote, "price", None)
    at = getattr(quote, "as_of", None)
    if not price or not at:
        return None
    moment = datetime.fromtimestamp(float(at), tz=timezone.utc)
    return Live(price=float(price), at=moment, session=moment.astimezone(ET).date())
