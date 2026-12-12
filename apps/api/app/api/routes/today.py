"""Today (revamp C1): `/api/today/*`, read-only and public.

Public like /api/live/quotes and /api/data/daily, which the Research tab
reads signed out. Like /api/live/quotes there is no per-client rate limit;
the provider call rate is bounded by the shared quote cache (30 s) and the
per-request caps below. Symbols are checked as /api/trades checks them
(letters, digits, dot, dash; uppercased; de-duplicated), so nothing else is
sent to the provider.

Each route reads the database first and closes the session before the one
await for quotes (trap 13).
"""
from __future__ import annotations

import asyncio
import re
from datetime import date, datetime, timezone
from typing import Callable, List, Optional

from fastapi import APIRouter, Depends, HTTPException, Query, Response
from pydantic import BaseModel
from sqlalchemy.orm import Session, sessionmaker

from app.db.session import get_db
from app.services import today_service as today

router = APIRouter(prefix="/api/today", tags=["today"])

MAX_SYMBOLS = 50
SECTOR_LIMIT_DEFAULT, SECTOR_LIMIT_MAX = 20, 50
LARGEST_DEFAULT, LARGEST_MAX = 12, 30
SYMBOL = re.compile(r"^[A-Z0-9][A-Z0-9.\-]{0,11}$")


def _now() -> datetime:
    return datetime.now(timezone.utc)


def _quotes():
    """The shared live-quote cache. A seam for tests."""
    from app.services.live_quote_service import live_quote_service
    return live_quote_service


# ── shapes ───────────────────────────────────────────────────────────────────


class MoveView(BaseModel):
    symbol: str
    price: Optional[float] = None
    previous_close: Optional[float] = None
    move_pct: Optional[float] = None
    # The quote's own time (the last trade) and the New York session it is
    # from: on a weekend or before the open, the last session's move.
    quote_as_of: Optional[datetime] = None
    checked_at: Optional[datetime] = None
    session_date: Optional[date] = None
    # The average of the last 14 true ranges over completed, adjusted
    # sessions, in dollars and as a share of the last completed close.
    range: Optional[float] = None
    range_pct: Optional[float] = None
    range_through: Optional[date] = None
    range_sessions: int = today.RANGE_SESSIONS
    # The range's last session is older than the market's (SPY's).
    range_behind: bool = False
    # move_pct ÷ range_pct, signed.
    ratio: Optional[float] = None
    # range_pct is under today.MIN_RANGE_PCT (0.10%): no ratio, by design,
    # not for want of data. `reason` says so.
    range_below_floor: bool = False
    # The session went ex-dividend (its stored bar carries the payout): the
    # payout per share. Added back in `ratio` only; move_pct is the price's
    # own move.
    ex_dividend: Optional[float] = None
    reason: Optional[str] = None


class MovesView(BaseModel):
    market_open: bool
    moves: List[MoveView]


class WeekView(BaseModel):
    week_start: date
    week_end: date
    sessions: int
    # Chaikin Money Flow for that week's sessions, −1 to +1.
    cmf: Optional[float] = None


class SectorView(BaseModel):
    etf: str
    name: str
    sector: str
    weeks: List[WeekView]
    # Adjusted close now ÷ five sessions ago − 1.
    return_5d: Optional[float] = None
    as_of: Optional[date] = None
    reason: Optional[str] = None


class SectorStocksView(BaseModel):
    etf: str
    sector: str
    universe: str = today.UNIVERSE_LABEL
    # Members of the list in this sector.
    universe_count: int
    # Members of the list with no sector at all, so in no sector's stocks.
    unassigned: int
    market_open: bool
    stocks: List[MoveView]


class CompanyView(BaseModel):
    symbol: str
    name: Optional[str] = None
    market_cap: float
    market_cap_as_of: Optional[datetime] = None
    move: MoveView


class LargestView(BaseModel):
    universe: str = today.UNIVERSE_LABEL
    universe_count: int
    missing_market_cap: int
    oldest_as_of: Optional[datetime] = None
    market_open: bool
    companies: List[CompanyView]


# ── helpers ──────────────────────────────────────────────────────────────────


def parse_symbols(raw: str) -> List[str]:
    seen: List[str] = []
    for part in raw.split(","):
        sym = part.strip().upper()
        if not sym:
            continue
        if not SYMBOL.match(sym):
            raise HTTPException(status_code=422, detail=f"Not a ticker symbol: {part.strip()[:16]!r}.")
        if sym not in seen:
            seen.append(sym)
    if not seen:
        raise HTTPException(status_code=422, detail="Give at least one ticker symbol.")
    if len(seen) > MAX_SYMBOLS:
        raise HTTPException(status_code=422, detail=f"At most {MAX_SYMBOLS} symbols at a time.")
    return seen


def _view(m: today.Move) -> MoveView:
    return MoveView(**m.__dict__)


async def _moves(db: Session, symbols: List[str], now: datetime) -> List[today.Move]:
    """Stored bars first, then the session is closed, then the one await."""
    since, through = today.window(now)
    bars = today.load_bars(db, symbols, since, through)
    market_last = today.latest_session(db, today.BENCHMARK)
    db.close()
    quotes = await _quotes().get_quotes(symbols)
    return today.build_moves(symbols, bars, quotes, market_last)


# ── routes ───────────────────────────────────────────────────────────────────


@router.get("/moves", response_model=MovesView)
async def moves(
    symbols: str = Query(..., description="Comma-separated tickers, at most 50."),
    db: Session = Depends(get_db),
) -> MovesView:
    """Today's move against each stock's normal day."""
    wanted = parse_symbols(symbols)
    now = _now()
    rows = await _moves(db, wanted, now)
    return MovesView(market_open=today.market_open(now, rows), moves=[_view(m) for m in rows])


@router.get("/sectors", response_model=List[SectorView])
def sectors(db: Session = Depends(get_db)) -> List[SectorView]:
    """Where money moved: five weekly Chaikin Money Flow values per sector
    fund, and its 5-day return. Changes once a day; computed once per stored
    session."""
    return [
        SectorView(etf=r.etf, name=r.name, sector=r.sector,
                   weeks=[WeekView(**w.__dict__) for w in r.weeks],
                   return_5d=r.return_5d, as_of=r.as_of, reason=r.reason)
        for r in today.sectors(db, _now())
    ]


@router.get("/sectors/{etf}/stocks", response_model=SectorStocksView)
async def sector_stocks(
    etf: str,
    limit: int = Query(SECTOR_LIMIT_DEFAULT, ge=1, le=SECTOR_LIMIT_MAX),
    db: Session = Depends(get_db),
) -> SectorStocksView:
    """A sector's members of the large-company list, most unusual first. Rows whose
    normal day is behind the market come after the current ones, flagged."""
    key = etf.upper()
    if key not in today.SECTOR_BY_ETF:
        raise HTTPException(status_code=404, detail="Not one of the 11 sector funds.")
    members = today.sector_members(key)
    now = _now()
    rows = today.rank(await _moves(db, members, now))
    return SectorStocksView(
        etf=key, sector=today.SECTOR_BY_ETF[key][1], universe_count=len(members),
        unassigned=len(today.unassigned()),
        market_open=today.market_open(now, rows), stocks=[_view(m) for m in rows[:limit]],
    )


@router.get("/largest", response_model=LargestView)
async def largest(
    limit: int = Query(LARGEST_DEFAULT, ge=1, le=LARGEST_MAX),
    db: Session = Depends(get_db),
) -> LargestView:
    """For someone with no stocks yet: the largest companies on the list by
    stored market value, one share class each, each with its move today. Every row says when its
    market value was last read."""
    companies, missing, count = today.largest(db, limit)
    now = _now()
    rows = await _moves(db, [c.symbol for c in companies], now) if companies else []
    by_symbol = {m.symbol: m for m in rows}
    dates = [c.market_cap_as_of for c in companies if c.market_cap_as_of]
    return LargestView(
        universe_count=count, missing_market_cap=missing, oldest_as_of=min(dates) if dates else None,
        market_open=today.market_open(now, rows),
        companies=[
            CompanyView(symbol=c.symbol, name=c.name, market_cap=c.market_cap,
                        market_cap_as_of=c.market_cap_as_of, move=_view(by_symbol[c.symbol]))
            for c in companies
        ],
    )


# ── Market today (revamp E1) ─────────────────────────────────────────────────

from app.data import today_markets as catalogue  # noqa: E402
from app.services import today_markets_service as markets_svc  # noqa: E402
from app.services.price_data_service import last_completed_session  # noqa: E402
from app.core.concurrency import TTLCache  # noqa: E402
from app.services.intraday_chart_service import (  # noqa: E402
    IntradayUnavailable,
    NoIntradayPrices,
)


def _intraday():
    """The shared intraday chart service. A seam for tests."""
    from app.services.intraday_chart_service import intraday_chart_service
    return intraday_chart_service


class MarketEntryView(BaseModel):
    id: str
    symbol: str
    name: str
    short_name: str
    # index | fund
    kind: str
    # broad | international | industry | sector | commodity | rates | volatility
    group: str
    # What the card's number is: "S&P 500 index level", "GLD fund price, in dollars" (R27).
    number_is: str
    # points | usd
    unit: str
    tracks: Optional[str] = None
    # The member list behind Top 3 / Bottom 3 (revamp E2), or None.
    members: Optional[str] = None
    members_note: Optional[str] = None
    default_on: bool
    basis_text: str
    # Stored daily closes: the first and last date. None when nothing is stored.
    history_starts: Optional[date] = None
    through: Optional[date] = None
    # Ranges offered: 1D and 1W from intraday prices, and each daily range the
    # stored history reaches back to (R30). The others are in `not_covered`.
    ranges: List[str]
    not_covered: List[str]


class MarketsView(BaseModel):
    checked_on: str
    entries: List[MarketEntryView]


class SeriesPointView(BaseModel):
    # A New York trading date ("2026-12-04") for daily points, a UTC time for
    # intraday bars and for a live last value.
    t: str
    v: float


class MarketSeriesView(BaseModel):
    id: str
    symbol: str
    range: str
    # False: the stored history doesn't reach this range's start, or prices
    # can't be had; `reason` says which. No points then.
    covered: bool
    # index_level | split_adjusted_close
    basis: str
    basis_text: str
    history_starts: Optional[date] = None
    # 5min | 30min | 1d
    interval: Optional[str] = None
    # Daily ranges start with `first`; intraday ranges start at the first bar
    # and are measured from `first`, the close before them.
    points: List[SeriesPointView] = []
    first: Optional[SeriesPointView] = None
    first_label: Optional[str] = None
    last: Optional[SeriesPointView] = None
    # `last` is the live quote (never stored), not a stored close.
    last_is_live: bool = False
    last_at: Optional[datetime] = None
    # last ÷ first − 1 (R28).
    change_pct: Optional[float] = None
    # The last stored daily close used.
    through: Optional[date] = None
    as_of: datetime
    warnings: List[str] = []
    reason: Optional[str] = None


def _series_view(s: markets_svc.Series) -> MarketSeriesView:
    point = lambda p: SeriesPointView(t=p.t, v=p.v) if p is not None else None  # noqa: E731
    return MarketSeriesView(
        id=s.id, symbol=s.symbol, range=s.range, covered=s.covered, basis=s.basis,
        basis_text=s.basis_text, history_starts=s.history_starts, interval=s.interval,
        points=[point(p) for p in s.points], first=point(s.first), first_label=s.first_label,
        last=point(s.last), last_is_live=s.last_is_live, last_at=s.last_at,
        change_pct=s.change_pct, through=s.through, as_of=s.as_of, warnings=s.warnings,
        reason=s.reason,
    )


# R38: a series answers in 0.5 s once warm. The live last point comes from
# the shared 30-second quote cache; when that has to ask the provider and the
# provider is slow, the series does not wait: it ends on the stored close and
# says so. The shared fetch carries on (shielded) and fills the cache for the
# next request.
QUOTE_WAIT_SECONDS = 1.0


async def _bounded_live(symbol: str):
    try:
        quotes = await asyncio.wait_for(asyncio.shield(_quotes().get_quotes([symbol])), QUOTE_WAIT_SECONDS)
    except asyncio.TimeoutError:
        return None, "The latest price took too long to fetch; the range ends on its last stored close or bar."
    except Exception:
        return None, "The latest price couldn't be fetched; the range ends on its last stored close or bar."
    return markets_svc.live_of(quotes.get(symbol)), None


def _catalogue_spans(db: Session, latest: date):
    """Per symbol: (first stored, last stored, {range: last stored date on or
    before the range's start}). One grouped query for the spans and one per
    daily range; kept five minutes (R38)."""
    key = ("catalogue_spans", latest)
    cached = markets_svc._stored.peek(key)
    if cached is not None:
        return cached
    symbols = [e.symbol for e in catalogue.CATALOGUE]
    spans = markets_svc.stored_spans(db, symbols)
    starts = {r: markets_svc.last_on_or_before(db, symbols, markets_svc.anchor(r, latest))
              for r in markets_svc.DAILY}
    days = markets_svc.market_days(db)
    found = (spans, starts, days)
    markets_svc._stored.put(key, found)
    return found


@router.get("/markets", response_model=MarketsView)
def markets(db: Session = Depends(get_db)) -> MarketsView:
    """The catalogue Market today's cards and search are drawn from. Live
    numbers come from /api/live/quotes with each entry's `symbol`. A daily
    range is offered only when the series route would draw it, judged
    against the last completed session."""
    latest = last_completed_session(_now())
    spans, starts, days = _catalogue_spans(db, latest)
    out: List[MarketEntryView] = []
    for e in catalogue.CATALOGUE:
        first, last = spans.get(e.symbol, (None, None))
        daily = [r for r in markets_svc.DAILY
                 if markets_svc.coverage(r, first, starts[r].get(e.symbol), last, latest, latest, days) is None]
        offered = [r for r in markets_svc.RANGES if r in markets_svc.INTRADAY or r in daily]
        out.append(MarketEntryView(
            id=e.id, symbol=e.symbol, name=e.name, short_name=e.short_name, kind=e.kind,
            group=e.group, number_is=e.number_is, unit=e.unit, tracks=e.tracks, members=e.members,
            members_note=e.members_note, default_on=e.default_on,
            basis_text=markets_svc.BASIS[e.kind][1], history_starts=first, through=last,
            ranges=offered, not_covered=[r for r in markets_svc.RANGES if r not in offered],
        ))
    return MarketsView(checked_on=catalogue.CHECKED_ON, entries=out)


# R38: ten requests for one series at once were 0.61 s for 10Y in production
# (2026-12-06), most of it building and serialising ~2,500 points ten times.
# The finished answer is kept 30 seconds (the quote cache's own age) and built
# once however many ask at the same moment. The key holds everything the
# answer depends on, so a new quote, a new stored close or a new intraday
# chart is a new answer.
SERIES_TTL_SECONDS = 30.0
_series_cache: TTLCache = TTLCache(ttl=SERIES_TTL_SECONDS, max_entries=512)


async def _chart_or_error(symbol: str, range_key: str):
    try:
        return await _intraday().chart(symbol, range_key.lower())
    except (NoIntradayPrices, IntradayUnavailable) as exc:
        return exc


@router.get("/markets/{entry_id}/series", response_model=MarketSeriesView)
async def market_series(
    entry_id: str,
    range_key: str = Query("1D", alias="range", pattern="^(1D|1W|1M|3M|6M|YTD|1Y|5Y|10Y)$"),
    db: Session = Depends(get_db),
) -> Response:
    """One entry's series for a range: stored closes (daily ranges) or
    intraday bars (1D, 1W), with the change from the range's first value to
    the latest price. Reads stored rows only and writes nothing."""
    entry = catalogue.BY_ID.get(entry_id)
    if entry is None:
        raise HTTPException(status_code=404, detail="Not in the Market today catalogue.")
    now = _now()
    latest = last_completed_session(now)
    closes: List[markets_svc.Close] = []
    days = markets_svc.MarketDays()
    if range_key != "1D":
        closes = markets_svc.load_closes(db, entry.symbol)
        days = markets_svc.market_days(db)
        history_starts = closes[0].day if closes else None
    else:
        history_starts = markets_svc.stored_spans(db, [entry.symbol]).get(entry.symbol, (None, None))[0]
    db.close()  # trap 13: nothing below holds a connection

    chart = None
    if range_key in markets_svc.INTRADAY:
        # The quote and the bars are asked for together, not one after the other.
        (live, quote_note), chart = await asyncio.gather(
            _bounded_live(entry.symbol), _chart_or_error(entry.symbol, range_key))
    else:
        live, quote_note = await _bounded_live(entry.symbol)

    def build() -> MarketSeriesView:
        if range_key in markets_svc.INTRADAY:
            if isinstance(chart, Exception):
                if range_key == "1W":
                    series = markets_svc.weekly_from_daily(
                        entry, closes, live, days, latest, now,
                        "Prices through the day aren't available for this week.")
                else:
                    basis, text = markets_svc.BASIS[entry.kind]
                    series = markets_svc.Series(
                        id=entry.id, symbol=entry.symbol, range=range_key, covered=False, basis=basis,
                        basis_text=text, as_of=now, reason="Prices through the day aren't available right now.")
            else:
                series = markets_svc.intraday_series(entry, range_key, chart, live, now)
            series.history_starts = history_starts
        else:
            series = markets_svc.daily_series(entry, range_key, closes, live, days, latest, now)
        if quote_note and series.covered:
            series.warnings.append(quote_note)
        return _series_view(series)

    async def load() -> bytes:
        return build().model_dump_json().encode()

    key = (
        entry.id, range_key, latest,
        (live.price, live.at) if live else None, quote_note,
        (closes[-1].day, len(closes)) if closes else None,
        (type(chart).__name__, getattr(chart, "as_of", None)) if chart is not None else None,
    )
    body = await _series_cache.get(key, load)
    return Response(content=body, media_type="application/json")


# ── Market today: top and bottom movers (revamp E2) ──────────────────────────

from app.core.concurrency import TTLCache as _MoversCache  # noqa: E402
from app.services import today_movers_service as movers_svc  # noqa: E402
from app.services.today_service import list_members  # noqa: E402

# The live end asks the shared quote cache for every member (six provider
# calls when cold). It never holds the answer up: past this the ranking falls
# back to stored closes and says so; the shielded fetch carries on and fills
# the cache for the next request.
MOVERS_QUOTE_WAIT_SECONDS = 2.0
MOVERS_STORED_TTL = 300.0
_movers_cache = _MoversCache(ttl=MOVERS_STORED_TTL, max_entries=256)


class MoverView(BaseModel):
    symbol: str
    name: Optional[str] = None
    # On today's share basis: a close before a split is divided by it.
    start_close: float
    # A stored close, or the live quote when `end_is_live`.
    end_close: float
    change_pct: float


class NotRankedView(BaseModel):
    no_start_close: int = 0
    no_end_close: int = 0
    # The quote is missing, or from a session other than the one most quotes
    # share (a ticker that no longer trades, or an odd timestamp).
    no_current_price: int = 0
    # The latest price is more than 40% from the last stored close, which is
    # older than the quote: a split may not be stored yet.
    price_basis_unsure: int = 0
    # Market value today under $1 billion: no longer a large company (a
    # failed bank, a ticker now used by a tiny company).
    not_large: int = 0


class MoversView(BaseModel):
    id: str
    # The member list, or None for an entry without one (`reason` says why).
    members: Optional[str] = None
    members_label: Optional[str] = None
    members_source: Optional[str] = None
    members_as_of: Optional[date] = None
    member_count: int = 0
    ranked: int = 0
    # The session the change is measured from; None for 1D (the provider's previous close).
    start: Optional[date] = None
    end_requested: Optional[date] = None
    # The session ranked through: a stored date, or the quotes' session.
    end_used: Optional[date] = None
    end_is_live: bool = False
    quotes_as_of: Optional[datetime] = None
    basis_text: str = movers_svc.BASIS_TEXT
    top: List[MoverView] = []
    bottom: List[MoverView] = []
    not_ranked: NotRankedView = NotRankedView()
    warnings: List[str] = []
    reason: Optional[str] = None
    # The first live prices since a deploy are still on their way: ask once
    # more in a few seconds for a ranking on them. Not a loop.
    prices_pending: bool = False


# The members' recorded splits, loaded once a day (one scan, ~525 rows) and
# applied per request: a 5Y or 10Y range used to read ~1.3M price rows for
# its splits, on the event loop (1.2 s warm, 33 s cold in production).
_split_set: dict = {"day": None, "rows": None}


def _day_splits(db: Session, members: List[str]) -> movers_svc.SplitRows:
    key = (date.today(), tuple(members))
    if _split_set["day"] != key or _split_set["rows"] is None:
        _split_set["rows"] = movers_svc.split_rows(db, members)
        _split_set["day"] = key
    return _split_set["rows"]


def _stored_inputs_now(db: Session, members: List[str], start: Optional[date], end: date):
    """Stored closes through a past end: grouped queries, whatever the member
    count. Runs off the event loop (`_off_loop`)."""
    used = movers_svc.end_used(db, members, end)
    lag = markets_svc.market_days(db).count(used, end) if used else 0
    first = start or (movers_svc.previous_session(db, members, used) if used else None)
    wanted = [d for d in (first, used) if d is not None]
    closes = movers_svc.closes_on(db, members, wanted) if wanted else {}
    splits = movers_svc.splits_between(_day_splits(db, members), first, used) if first and used else {}
    return (first, used, lag, closes, splits)


def _live_inputs_now(db: Session, members: List[str], start: Optional[date]):
    if start is None:
        return ({}, {}, {})
    return (movers_svc.closes_on(db, members, [start]),
            movers_svc.splits_between(_day_splits(db, members), start, None),
            movers_svc.last_stored(db, members))


async def _off_loop(db: Session, work, *args):
    """Runs `work(session, *args)` in a worker thread with its own session,
    after closing the request's (trap 13): the movers' stored-price queries
    must never hold the event loop (they did, for up to 33 s, 2026-12-06)."""
    bind = db.get_bind()
    db.close()

    def run():
        own = sessionmaker(bind=bind, autoflush=False, autocommit=False, future=True)()
        try:
            return work(own, *args)
        finally:
            own.close()

    return await asyncio.to_thread(run)


async def _stored_inputs(db: Session, members: List[str], start: Optional[date], end: date):
    """Kept five minutes per (start, end)."""
    key = ("stored_inputs", start, end)
    found = _movers_cache.peek(key)
    if found is None:
        found = await _off_loop(db, _stored_inputs_now, members, start, end)
        _movers_cache.put(key, found)
    return found


def _stored_movers(inputs, members: List[str], end: date, small) -> movers_svc.Ranking:
    first, used, lag, closes, splits = inputs
    return movers_svc.stored_ranking(members, first, end, closes, splits, used, lag, small)


def _members():
    """The members' quote set (revamp E2c). A seam for tests."""
    from app.services.member_quotes import member_quotes
    return member_quotes


def _movers_view(entry, r: movers_svc.Ranking, named: dict, pending: bool = False,
                 members: Optional[str] = None) -> MoversView:
    view = lambda m: MoverView(symbol=m.symbol, name=named.get(m.symbol), start_close=round(m.start_close, 6),  # noqa: E731
                               end_close=m.end_close, change_pct=m.change_pct)
    return MoversView(
        id=entry.id, members=members or entry.members, members_label=movers_svc.LIST_LABEL,
        members_source=movers_svc.LIST_SOURCE, members_as_of=movers_svc.LIST_AS_OF,
        member_count=r.member_count, ranked=r.ranked, start=r.start, end_requested=r.end_requested,
        end_used=r.end_used, end_is_live=r.end_is_live, quotes_as_of=r.quotes_as_of,
        top=[view(m) for m in r.top], bottom=[view(m) for m in r.bottom],
        not_ranked=NotRankedView(**r.not_ranked.__dict__), warnings=r.warnings, reason=r.reason,
        prices_pending=pending,
    )


@router.get("/markets/{entry_id}/movers", response_model=MoversView)
async def market_movers(
    entry_id: str,
    start: Optional[date] = Query(None, description="The session the range is measured from. "
                                                    "Omitted with `end` omitted: 1D, from each quote's previous close."),
    end: Optional[date] = Query(None, description="A past session to rank through. Omitted: the latest price."),
    preview: bool = Query(False, description="Rank although the section is switched off (testing, evidence)."),
    db: Session = Depends(get_db),
) -> MoversView:
    """The entry's top 3 and bottom 3 members between two points, on one
    basis, with how many of how many were ranked (R31). Reads stored rows
    and the shared quote cache; writes nothing."""
    entry = catalogue.BY_ID.get(entry_id)
    if entry is None:
        raise HTTPException(status_code=404, detail="Not in the Market today catalogue.")
    ranked_list = catalogue.RANKED.get(entry.id)
    if ranked_list is None:
        return MoversView(id=entry.id, reason=entry.members_note or "Livermore has no member list for this.")
    if end is not None and start is None:
        raise HTTPException(status_code=422, detail="A past `end` needs a `start`.")
    if start is not None and end is not None and start >= end:
        raise HTTPException(status_code=422, detail="`start` must be before `end`.")
    if not preview:
        # Switched off until the ranking's prices are decided: the catalogue
        # offers no members, and the answer says so. `preview=true` still ranks.
        return MoversView(id=entry.id, reason=entry.members_note or catalogue.RANKING_OFF_NOTE)
    members = list_members()

    if end is not None:
        inputs = await _stored_inputs(db, members, start, end)
        # Today's market values screen out members that are no longer large
        # companies, for a past range too: whatever set of member quotes is
        # at hand, however old.
        snap = await _members().snapshot(members, MOVERS_QUOTE_WAIT_SECONDS)
        small = movers_svc.small_companies(snap.quotes) if snap.quotes else None
        ranking = _stored_movers(inputs, members, end, small)
        pending = False
    else:
        key = ("live_inputs", start)
        inputs = _movers_cache.peek(key)
        if inputs is None:
            inputs = await _off_loop(db, _live_inputs_now, members, start)
            _movers_cache.put(key, inputs)
        snap = await _members().snapshot(members, MOVERS_QUOTE_WAIT_SECONDS)
        pending = snap.pending
        if snap.current and snap.quotes:
            ranking = movers_svc.live_ranking(members, start, snap.quotes, *inputs)
        else:
            latest = last_completed_session(_now())
            # Screened on whatever market values are at hand, so a ticker that
            # is no longer a large company can't come back through here.
            small = movers_svc.small_companies(snap.quotes) if snap.quotes else None
            ranking = _stored_movers(await _stored_inputs(db, members, start, latest), members, latest, small)
            if snap.pending:
                why = "Latest prices are on their way; ranked on stored closes for now."
            elif snap.quotes:
                why = "Latest prices aren't current yet; ranked on stored closes for now."
            else:
                why = "Latest prices couldn't be fetched; ranked on stored closes instead."
            ranking.warnings.insert(0, why)
    named = await _off_loop(db, movers_svc.names, [m.symbol for m in ranking.top + ranking.bottom])
    return _movers_view(entry, ranking, named, pending, members=ranked_list)
