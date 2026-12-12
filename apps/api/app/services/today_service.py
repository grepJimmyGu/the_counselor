"""Today (revamp C1): how unusual each stock's move is, and where money moved.

Read-only arithmetic over stored daily bars and the shared live-quote cache.
No table, no job, no write, and no provider call beyond the quote batch that
/api/live/quotes already makes for the same symbols.

Unusual today = today's % move ÷ the stock's average daily range, where

  - the average daily range is the plain average of the last 14 true ranges,
    TR = max(H − L, |H − prev C|, |L − prev C|), over the 15 most recent
    COMPLETED sessions in `price_bars`, adjusted: high and low are scaled by
    adjusted_close ÷ close, as the app does, so a split inside the window is
    not a range. Today's partial session is never in it. This is the app's
    `PriceLevels.averageRange` formula (a plain average, not Wilder's
    smoothing);
  - today's move is the live quote against the provider's prior close
    (price − change), with the quote's own time and the New York session date
    it belongs to; on a weekend, a holiday or before the open that is the last
    session's move, and `session_date` says which;
  - range % = average range ÷ the last completed adjusted close; ratio =
    move % ÷ range %, signed;
  - no ratio when range % is under `MIN_RANGE_PCT` (0.10%): a normal day of a
    few cents (a Treasury-bill fund's is about 2 cents on $100) makes one cent
    of price look like half a day, and such a fund would top the list on any
    move. The row says so (`range_below_floor`) and keeps its move;
  - on a session whose bar is already stored with a dividend (an ex-dividend
    day), the RATIO is computed from the move with the payout added back,
    because the quote's previous close is raw while the normal day is
    adjusted. `move_pct` stays the price's own move, as every other screen
    shows it. During the session itself nothing stored or fetched names
    today's payout, so it is not corrected then.

Where money moved = Chaikin Money Flow per week, for each sector's ETF (the
11 Market Pulse uses): Σ(((2C − H − L) ÷ (H − L)) · V) ÷ ΣV over that week's
completed sessions. It is a price-and-volume reading of buying against selling
pressure inside each day, not a count of dollars. The multiplier is
scale-free within a day, so raw or adjusted prices give the same value.

A sector's stocks are the members of Livermore's large-company list
(`SP500_TICKERS`: the S&P 500 as it was, plus a few large names that are not
members, such as TSM and ASML; never shrunk), assigned by the static GICS map
in `russell3000_sectors.py` plus `SECTOR_ADDITIONS`. One share class per
company (`SHARE_CLASSES`).
"""
from __future__ import annotations

from dataclasses import dataclass, field
from datetime import date, datetime, time, timedelta, timezone
from typing import Dict, Iterable, List, Optional, Sequence, Tuple
from zoneinfo import ZoneInfo

from sqlalchemy import func, select
from sqlalchemy.orm import Session

from app.data.russell3000_sectors import RUSSELL3000_SECTORS
from app.data.sp500_tickers import SP500_TICKERS
from app.models.price_bar import PriceBar
from app.models.symbol import SymbolCache
from app.services.price_data_service import last_completed_session

ET = ZoneInfo("America/New_York")
RANGE_SESSIONS = 14
# The smallest normal day, as a share of price, that a move is rated against.
# Livermore's own choice, set between two measurements on production
# (2026-12-12): SGOV's normal day was 0.022% (two cents on $100, where one cent
# reads as half a day) and SHY's 0.207% (rated, and its rating reads sensibly).
# The smallest ordinary stock or broad fund measured was 1.48% (TLT).
MIN_RANGE_PCT = 0.001
BENCHMARK = "SPY"
WEEKS = 5

# The 11 sector ETFs Market Pulse uses, and the GICS label of each.
SECTORS: List[Tuple[str, str, str]] = [
    ("XLK", "Technology", "Information Technology"),
    ("XLC", "Communication", "Communication Services"),
    ("XLY", "Consumer Disc.", "Consumer Discretionary"),
    ("XLP", "Consumer Staples", "Consumer Staples"),
    ("XLV", "Healthcare", "Health Care"),
    ("XLF", "Financials", "Financials"),
    ("XLI", "Industrials", "Industrials"),
    ("XLE", "Energy", "Energy"),
    ("XLB", "Materials", "Materials"),
    ("XLRE", "Real Estate", "Real Estate"),
    ("XLU", "Utilities", "Utilities"),
]
SECTOR_BY_ETF = {etf: (name, gics) for etf, name, gics in SECTORS}

# What the list is: not the S&P 500 (it holds TSM, ASML and others that are
# not members), and never shrunk.
UNIVERSE_LABEL = "Livermore's large-company list"

# One row per company: the second share class of each pair is left out, and
# the one kept is the one the app's search lists first (checked 2026-12-06:
# "Alphabet" → GOOG, GOOGL; "Fox" → FOX, FOXA; "News Corp" → NWS, NWSA).
SHARE_CLASSES: Dict[str, str] = {"GOOGL": "GOOG", "FOXA": "FOX", "NWSA": "NWS"}

# List members the Russell 3000 map has no sector for, that still trade
# (a provider quote from the last session, 2026-12-04). The rest of the
# unassigned ones last traded months or years ago; they are counted, not
# guessed at. PARA's ticker now quotes another company and SBNY is the failed
# Signature Bank, so neither is given Paramount's or a bank's sector.
SECTOR_ADDITIONS: Dict[str, str] = {
    "ASML": "Information Technology",
    "TSM": "Information Technology",
    "STX": "Information Technology",
    "SNAP": "Communication Services",
    "AIV": "Real Estate",
    "PINE": "Real Estate",
}


def list_members() -> List[str]:
    """The large-company list, one share class per company."""
    return sorted(s for s in SP500_TICKERS if s not in SHARE_CLASSES)


def sector_of(symbol: str) -> Optional[str]:
    return RUSSELL3000_SECTORS.get(symbol) or SECTOR_ADDITIONS.get(symbol)


def sector_members(etf: str) -> List[str]:
    """The list's members in a sector, sorted."""
    gics = SECTOR_BY_ETF[etf][1]
    return [s for s in list_members() if sector_of(s) == gics]


def unassigned() -> List[str]:
    """Members with no sector: in no sector's list."""
    return [s for s in list_members() if sector_of(s) is None]


# ── bars ─────────────────────────────────────────────────────────────────────


@dataclass(frozen=True)
class Bar:
    day: date
    high: float      # adjusted
    low: float       # adjusted
    close: float     # adjusted
    raw_high: float
    raw_low: float
    raw_close: float
    volume: float
    dividend: float = 0.0   # paid per share, raw; on its ex-dividend session


def load_bars(db: Session, symbols: Iterable[str], since: date, through: date) -> Dict[str, List[Bar]]:
    """Completed sessions in [since, through] per symbol, oldest first. One query."""
    wanted = sorted(set(symbols))
    out: Dict[str, List[Bar]] = {s: [] for s in wanted}
    if not wanted:
        return out
    rows = db.execute(
        select(PriceBar.symbol, PriceBar.trading_date, PriceBar.high, PriceBar.low, PriceBar.close,
               PriceBar.adjusted_close, PriceBar.volume, PriceBar.dividend_amount)
        .where(PriceBar.symbol.in_(wanted), PriceBar.trading_date >= since, PriceBar.trading_date <= through)
        .order_by(PriceBar.symbol, PriceBar.trading_date)
    ).all()
    for sym, day, high, low, close, adj, volume, dividend in rows:
        if not close or close <= 0 or adj is None or adj <= 0:
            continue
        factor = float(adj) / float(close)
        out[sym].append(Bar(day, float(high) * factor, float(low) * factor, float(adj),
                            float(high), float(low), float(close), float(volume or 0),
                            float(dividend or 0.0)))
    return out


def latest_session(db: Session, symbol: str) -> Optional[date]:
    return db.execute(select(func.max(PriceBar.trading_date)).where(PriceBar.symbol == symbol)).scalar()


# ── the range ────────────────────────────────────────────────────────────────


@dataclass(frozen=True)
class Range:
    value: float          # dollars, adjusted
    pct: float            # ÷ the last completed adjusted close
    through: date         # the last session in the average
    last_close: float


def average_range(bars: Sequence[Bar]) -> Optional[Range]:
    """Plain average of the last 14 true ranges; needs 15 completed bars."""
    if len(bars) < RANGE_SESSIONS + 1:
        return None
    recent = bars[-(RANGE_SESSIONS + 1):]
    ranges = [
        max(today.high - today.low, abs(today.high - yesterday.close), abs(today.low - yesterday.close))
        for yesterday, today in zip(recent, recent[1:])
    ]
    value = sum(ranges) / len(ranges)
    last = recent[-1]
    return Range(value=value, pct=value / last.close, through=last.day, last_close=last.close)


# ── moves ────────────────────────────────────────────────────────────────────


@dataclass
class Move:
    symbol: str
    price: Optional[float] = None
    previous_close: Optional[float] = None
    move_pct: Optional[float] = None
    quote_as_of: Optional[datetime] = None
    checked_at: Optional[datetime] = None
    session_date: Optional[date] = None
    range: Optional[float] = None
    range_pct: Optional[float] = None
    range_through: Optional[date] = None
    range_sessions: int = RANGE_SESSIONS
    range_behind: bool = False
    ratio: Optional[float] = None
    # The normal day is under MIN_RANGE_PCT, so no ratio is given; not
    # missing data.
    range_below_floor: bool = False
    # The session went ex-dividend: the payout per share. It is added back in
    # the ratio only; move_pct stays the price's own move.
    ex_dividend: Optional[float] = None
    reason: Optional[str] = None


def _epoch(value: Optional[float]) -> Optional[datetime]:
    return datetime.fromtimestamp(value, tz=timezone.utc) if value else None


def session_of(moment: Optional[datetime]) -> Optional[date]:
    """The New York date a quote's last trade belongs to."""
    return moment.astimezone(ET).date() if moment else None


def build_moves(
    symbols: Sequence[str], bars: Dict[str, List[Bar]], quotes: Dict[str, object], market_last: Optional[date],
) -> List[Move]:
    out: List[Move] = []
    for sym in symbols:
        move = Move(symbol=sym)
        rng = average_range(bars.get(sym, []))
        if rng is not None:
            move.range, move.range_pct, move.range_through = rng.value, rng.pct, rng.through
            move.range_behind = market_last is not None and rng.through < market_last
        quote = quotes.get(sym)
        if quote is not None and getattr(quote, "price", None):
            price = float(quote.price)
            previous = price - float(quote.change or 0.0)
            move.price = price
            move.previous_close = previous
            move.move_pct = price / previous - 1 if previous > 0 else None
            move.quote_as_of = _epoch(getattr(quote, "as_of", None))
            move.checked_at = _epoch(getattr(quote, "checked_at", None))
            move.session_date = session_of(move.quote_as_of)
        # A completed, stored session that paid a dividend: the ratio is
        # measured with it added back; move_pct is left as the price moved.
        rated_move = move.move_pct
        stored = bars.get(sym) or []
        last = stored[-1] if stored else None
        if (move.move_pct is not None and move.previous_close and last is not None
                and last.dividend > 0 and move.session_date == last.day):
            move.ex_dividend = last.dividend
            rated_move = (move.price + last.dividend) / move.previous_close - 1
        if move.range_pct is not None and move.range_pct < MIN_RANGE_PCT:
            move.range_below_floor = True
        elif rated_move is not None and move.range_pct:
            move.ratio = rated_move / move.range_pct
        if move.price is None:
            move.reason = "No price for this symbol right now."
        elif move.range is None:
            move.reason = "Not enough stored daily prices for its normal day."
        elif move.range_below_floor:
            move.reason = FLOOR_REASON
        out.append(move)
    return out


FLOOR_REASON = (
    f"Its normal day is under {MIN_RANGE_PCT:.2%} of its price, "
    "too small to measure today's move against."
)


def market_open(now: datetime, moves: Sequence[Move]) -> bool:
    """A regular session is under way: a weekday between 9:30 and 16:00 New
    York time, and a quote is from today. Holidays are not known here; on
    one no quote is from today, so this is False."""
    now_et = now.astimezone(ET)
    if now_et.weekday() >= 5 or not (time(9, 30) <= now_et.time() < time(16, 0)):
        return False
    return any(m.session_date == now_et.date() for m in moves)


def window(now: datetime) -> Tuple[date, date]:
    """The dates to read: enough calendar days for 15 sessions, through the
    last completed one."""
    through = last_completed_session(now)
    return through - timedelta(days=40), through


# ── sectors ──────────────────────────────────────────────────────────────────


@dataclass(frozen=True)
class Week:
    week_start: date
    week_end: date
    sessions: int
    cmf: Optional[float]


@dataclass(frozen=True)
class SectorRow:
    etf: str
    name: str
    sector: str
    weeks: List[Week]
    return_5d: Optional[float]
    as_of: Optional[date]
    reason: Optional[str] = None


def weekly_cmf(bars: Sequence[Bar], weeks: int = WEEKS) -> List[Week]:
    """Chaikin Money Flow for each of the last `weeks` calendar weeks (Mon–Fri)
    of completed sessions, oldest first."""
    by_week: Dict[date, List[Bar]] = {}
    for bar in bars:
        monday = bar.day - timedelta(days=bar.day.weekday())
        by_week.setdefault(monday, []).append(bar)
    out: List[Week] = []
    for monday in sorted(by_week)[-weeks:]:
        days = by_week[monday]
        mfv = vol = 0.0
        for b in days:
            span = b.raw_high - b.raw_low
            mult = 0.0 if span == 0 else (2 * b.raw_close - b.raw_high - b.raw_low) / span
            mfv += mult * b.volume
            vol += b.volume
        out.append(Week(days[0].day, days[-1].day, len(days), (mfv / vol) if vol > 0 else None))
    return out


def five_day_return(bars: Sequence[Bar]) -> Optional[float]:
    if len(bars) < 6:
        return None
    return bars[-1].close / bars[-6].close - 1


# Computed once per last stored session, per process. A plain dict: no
# asyncio primitive (trap 22).
_sector_cache: Dict[date, List[SectorRow]] = {}


def sectors(db: Session, now: datetime) -> List[SectorRow]:
    etfs = [etf for etf, _, _ in SECTORS]
    key = db.execute(select(func.max(PriceBar.trading_date)).where(PriceBar.symbol.in_(etfs))).scalar()
    if key is not None and key in _sector_cache:
        return _sector_cache[key]
    through = last_completed_session(now)
    bars = load_bars(db, etfs, through - timedelta(days=7 * WEEKS + 14), through)
    rows = []
    for etf, name, gics in SECTORS:
        series = bars.get(etf, [])
        rows.append(SectorRow(
            etf=etf, name=name, sector=gics, weeks=weekly_cmf(series),
            return_5d=five_day_return(series), as_of=series[-1].day if series else None,
            reason=None if series else "No stored daily prices for this fund.",
        ))
    if key is not None:
        _sector_cache.clear()
        _sector_cache[key] = rows
    return rows


def rank(moves: Sequence[Move]) -> List[Move]:
    """Most unusual first by |ratio|. A ratio over a range that is behind the
    market comes after every current one, still flagged, so a stale normal
    day cannot put a stock at the top of "changing most today". Rows whose
    normal day is under the floor follow every rated one; rows with no ratio
    for want of data come last."""
    current = [m for m in moves if m.ratio is not None and not m.range_behind]
    behind = [m for m in moves if m.ratio is not None and m.range_behind]
    floored = [m for m in moves if m.ratio is None and m.range_below_floor]
    none = [m for m in moves if m.ratio is None and not m.range_below_floor]
    key = lambda m: -abs(m.ratio or 0.0)  # noqa: E731
    by_symbol = lambda m: m.symbol  # noqa: E731
    return sorted(current, key=key) + sorted(behind, key=key) + sorted(floored, key=by_symbol) + sorted(none, key=by_symbol)


# ── the largest ──────────────────────────────────────────────────────────────


@dataclass(frozen=True)
class Company:
    symbol: str
    name: Optional[str]
    market_cap: float
    market_cap_as_of: Optional[datetime]


def largest(db: Session, limit: int) -> Tuple[List[Company], int, int]:
    """(the top `limit` of the list by stored market cap, one share class
    per company; members missing a market cap; members in the list)."""
    members = list_members()
    rows = db.execute(
        select(SymbolCache.symbol, SymbolCache.name, SymbolCache.market_cap, SymbolCache.fundamentals_updated_at)
        .where(SymbolCache.symbol.in_(members))
    ).all()
    have = {r.symbol: r for r in rows if r.market_cap and r.market_cap > 0}
    ordered = sorted(have.values(), key=lambda r: -r.market_cap)[:limit]
    companies = [Company(r.symbol, r.name, float(r.market_cap), r.fundamentals_updated_at) for r in ordered]
    return companies, len(members) - len(have), len(members)
