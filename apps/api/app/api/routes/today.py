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

import re
from datetime import date, datetime, timezone
from typing import Callable, List, Optional

from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import BaseModel
from sqlalchemy.orm import Session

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
