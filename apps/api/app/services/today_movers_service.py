"""Market today (revamp E2): the top 3 and bottom 3 members of an entry
between two dates.

Members: only the S&P 500 entry has a list, Livermore's large-company list
(one share class per company), named as it is. The provider's index member
lists are not on our plan (402, checked 2026-12-06).

Change, on one basis for every member (R31): the price as traded, adjusted
for splits, dividends not included, the same basis as a fund's chart:

    change = end price × (product of the splits recorded after start, up to
             the end) ÷ close on start − 1

computed from `close` and `split_coefficient`, never `adjusted_close`.

Two ends:
  * A past session (`end` given): stored closes. Stored member prices lag
    (issue 33), so the ranking runs through the latest date on or before
    `end` that at least 90% of members have stored, `end_used`. More than 3
    sessions short of `end`, or fewer than half the members ranked, and no
    stocks are shown, with the reason.
  * The latest price (`end` omitted, as for every range button and a
    selection that ends on the chart's last point): each member's live
    quote, so the stocks agree with the chart, whose last point is the
    latest price. A member counts only if its quote is from the newest
    session among the quotes: the list holds tickers that no longer trade
    (issue 32), and a months-old last price would top the list. With no
    `start` either (1D), the change is the quote's own change on the day,
    from the provider's previous close, as the card's.

A member is ranked only with a price at both ends; the rest are counted by
reason.
"""
from __future__ import annotations

from dataclasses import dataclass, field
from datetime import date, datetime, timedelta, timezone
from typing import Dict, Iterable, List, Optional, Sequence, Set, Tuple
from zoneinfo import ZoneInfo

from sqlalchemy import and_, func, select
from sqlalchemy.orm import Session

from app.models.price_bar import PriceBar
from app.models.symbol import SymbolCache

ET = ZoneInfo("America/New_York")

SHOWN = 3
END_SHARE = 0.90            # of members with a stored close, for end_used
MAX_END_LAG = 3             # sessions end_used may fall short of end
MIN_RANKED_SHARE = 0.5      # of members ranked, or no stocks
END_LOOKBACK_DAYS = 14      # calendar days searched back for end_used
# A live price this far from the member's last stored close, when that close
# is older than the quote, may be a split not stored yet (E1's JUMP_GUARD).
SPLIT_GUARD = 0.40
# The list is kept by hand and holds tickers that are no longer large
# companies: a failed bank trading for cents (SBNY), a ticker now used by a
# tiny company (PARA). A member is ranked only if its live quote shows a
# market value of at least this. A quote with no market value isn't screened.
MIN_MARKET_VALUE = 1_000_000_000

BASIS_TEXT = "Price change as traded, adjusted for splits. Dividends are not included."
LIST_LABEL = "Livermore's large-company list"
LIST_SOURCE = "Livermore's own list of large US companies, kept by hand; close to but not the S&P 500"
LIST_AS_OF = date(2026, 5, 20)


@dataclass
class Mover:
    symbol: str
    name: Optional[str]
    start_close: float      # on today's share basis (split-adjusted)
    end_close: float        # a stored close, or the live quote
    change_pct: float


@dataclass
class NotRanked:
    no_start_close: int = 0
    no_end_close: int = 0
    no_current_price: int = 0
    price_basis_unsure: int = 0
    not_large: int = 0


@dataclass
class Ranking:
    member_count: int
    ranked: int = 0
    start: Optional[date] = None
    end_requested: Optional[date] = None
    end_used: Optional[date] = None
    end_is_live: bool = False
    quotes_as_of: Optional[datetime] = None
    top: List[Mover] = field(default_factory=list)
    bottom: List[Mover] = field(default_factory=list)
    not_ranked: NotRanked = field(default_factory=NotRanked)
    warnings: List[str] = field(default_factory=list)
    reason: Optional[str] = None


def _fmt(day: date) -> str:
    return f"{day:%b} {day.day}, {day.year}"


# ── stored prices: a fixed number of queries, whatever the member count ──────


def end_used(db: Session, members: Sequence[str], end: date) -> Optional[date]:
    """The latest date on or before `end` that at least 90% of members have
    stored. One grouped query."""
    rows = db.execute(
        select(PriceBar.trading_date, func.count(PriceBar.symbol))
        .where(PriceBar.symbol.in_(list(members)),
               PriceBar.trading_date <= end,
               PriceBar.trading_date >= end - timedelta(days=END_LOOKBACK_DAYS))
        .group_by(PriceBar.trading_date)
    ).all()
    need = END_SHARE * len(members)
    ok = [d for d, n in rows if n >= need]
    return max(ok) if ok else None


def previous_session(db: Session, members: Sequence[str], day: date) -> Optional[date]:
    """The session before `day` that at least 90% of members have stored."""
    return end_used(db, members, day - timedelta(days=1))


def closes_on(db: Session, members: Sequence[str], days: Sequence[date]) -> Dict[Tuple[str, date], float]:
    rows = db.execute(
        select(PriceBar.symbol, PriceBar.trading_date, PriceBar.close)
        .where(PriceBar.symbol.in_(list(members)), PriceBar.trading_date.in_(list(days)))
    ).all()
    return {(r[0], r[1]): float(r[2]) for r in rows}


def splits_after(db: Session, members: Sequence[str], start: date, through: Optional[date]) -> Dict[str, float]:
    """Each member's product of the splits recorded after `start` (through
    `through`, or to the newest stored day)."""
    query = select(PriceBar.symbol, PriceBar.split_coefficient).where(
        PriceBar.symbol.in_(list(members)), PriceBar.trading_date > start,
        PriceBar.split_coefficient != 1.0, PriceBar.split_coefficient > 0)
    if through is not None:
        query = query.where(PriceBar.trading_date <= through)
    out: Dict[str, float] = {}
    for symbol, split in db.execute(query).all():
        out[symbol] = out.get(symbol, 1.0) * float(split)
    return out


LAST_STORED_DAYS = 30


SplitRows = Dict[str, List[Tuple[date, float]]]


def split_rows(db: Session, members: Sequence[str]) -> SplitRows:
    """Every split ever recorded for the members (525 rows in production on
    2026-12-06), one scan. Kept for the day and applied per request, so a long
    range reads no price rows for its splits."""
    rows = db.execute(
        select(PriceBar.symbol, PriceBar.trading_date, PriceBar.split_coefficient)
        .where(PriceBar.symbol.in_(list(members)), PriceBar.split_coefficient != 1.0,
               PriceBar.split_coefficient > 0)
    ).all()
    out: SplitRows = {}
    for symbol, day, split in rows:
        out.setdefault(symbol, []).append((day, float(split)))
    return out


def splits_between(rows: SplitRows, start: date, through: Optional[date]) -> Dict[str, float]:
    """Each member's product of the splits after `start`, through `through`
    (or all later ones): the same answer as `splits_after`, from the day's set."""
    out: Dict[str, float] = {}
    for symbol, days in rows.items():
        for day, split in days:
            if day > start and (through is None or day <= through):
                out[symbol] = out.get(symbol, 1.0) * split
    return out


def last_stored(db: Session, members: Sequence[str], today: Optional[date] = None) -> Dict[str, Tuple[date, float]]:
    """Each member's last stored day and close, looking back 30 days only (a
    member with nothing stored for a month has no current basis anyway): one
    grouped query. Over all rows it read three million (0.30 s warm in
    production); over 30 days 0.04 s."""
    since = (today or date.today()) - timedelta(days=LAST_STORED_DAYS)
    newest = (select(PriceBar.symbol.label("symbol"), func.max(PriceBar.trading_date).label("day"))
              .where(PriceBar.symbol.in_(list(members)), PriceBar.trading_date >= since)
              .group_by(PriceBar.symbol).subquery())
    rows = db.execute(
        select(PriceBar.symbol, PriceBar.trading_date, PriceBar.close)
        .join(newest, and_(PriceBar.symbol == newest.c.symbol, PriceBar.trading_date == newest.c.day))
    ).all()
    return {r[0]: (r[1], float(r[2])) for r in rows}


def names(db: Session, symbols: Iterable[str]) -> Dict[str, Optional[str]]:
    wanted = list(symbols)
    if not wanted:
        return {}
    return {r[0]: r[1] for r in db.execute(
        select(SymbolCache.symbol, SymbolCache.name).where(SymbolCache.symbol.in_(wanted))).all()}


# ── ranking ──────────────────────────────────────────────────────────────────


def order(movers: List[Mover]) -> Tuple[List[Mover], List[Mover]]:
    """Top 3 by change, bottom 3 weakest first; ties by symbol. With fewer
    than six ranked, a member appears in one list only."""
    best = sorted(movers, key=lambda m: (-m.change_pct, m.symbol))
    worst = sorted(movers, key=lambda m: (m.change_pct, m.symbol))
    top = best[:SHOWN]
    bottom = [m for m in worst if m not in top][:SHOWN]
    return top, bottom


def small_companies(quotes: Dict[str, object]) -> Set[str]:
    """Members whose quote shows a market value under $1 billion."""
    out: Set[str] = set()
    for symbol, q in quotes.items():
        value = getattr(q, "market_cap", None)
        if value is not None and float(value) < MIN_MARKET_VALUE:
            out.add(symbol)
    return out


def _say_small(r: Ranking, past: bool) -> None:
    n = r.not_ranked.not_large
    if not n:
        return
    today = " today" if past else ""
    r.warnings.append(
        f"{n} member{'s' if n > 1 else ''} left out: market value{today} under $1 billion, so no longer a "
        "large company" + (" (today's value is used for a past range too)." if past else ".")
    )


def _finish(r: Ranking, movers: List[Mover]) -> Ranking:
    r.ranked = len(movers)
    if r.ranked < MIN_RANKED_SHARE * r.member_count:
        r.reason = (f"Only {r.ranked} of {r.member_count} members have prices at both ends, too few to "
                    "rank fairly.")
        return r
    r.top, r.bottom = order(movers)
    return r


def stored_ranking(
    members: Sequence[str], start: Optional[date], end: date, closes: Dict[Tuple[str, date], float],
    splits: Dict[str, float], used: Optional[date], lag: int, small: Optional[Set[str]] = None,
) -> Ranking:
    """End on a stored session. `used`: end_used; `lag`: sessions between it
    and `end`. `start` None ranks the session before `used` (closes must
    hold both). `small`: members screened out on today's market value; None
    when market values couldn't be had (nothing screened, and said so)."""
    r = Ranking(member_count=len(members), start=start, end_requested=end, end_used=used)
    if used is None:
        r.reason = f"Too few members have a stored close on or before {_fmt(end)}."
        return r
    if lag > MAX_END_LAG:
        r.reason = (f"Members' stored prices run through {_fmt(used)}, {lag} sessions before "
                    f"{_fmt(end)}; a ranking that old isn't the range shown.")
        return r
    if lag > 0:
        r.warnings.append(f"Ranked through {_fmt(used)}, the latest day most members have a stored close.")
    if small is None:
        r.warnings.append("Market values couldn't be checked, so companies under $1 billion were not left out.")
    movers: List[Mover] = []
    for s in members:
        if small and s in small:
            r.not_ranked.not_large += 1
            continue
        first, last = closes.get((s, start)), closes.get((s, used))
        if first is None or first <= 0:
            r.not_ranked.no_start_close += 1
            continue
        if last is None:
            r.not_ranked.no_end_close += 1
            continue
        adjusted_first = first / splits.get(s, 1.0)
        movers.append(Mover(symbol=s, name=None, start_close=adjusted_first, end_close=last,
                            change_pct=last / adjusted_first - 1))
    _say_small(r, past=True)
    return _finish(r, movers)


def quote_session(quote) -> Optional[date]:
    at = getattr(quote, "as_of", None)
    if not at:
        return None
    return datetime.fromtimestamp(float(at), tz=timezone.utc).astimezone(ET).date()


def newest_session(sessions: Iterable[Optional[date]]) -> Optional[date]:
    """The latest session that at least half the priced quotes share. One
    quote dated ahead of the rest (an odd timestamp, the first minute after
    the open) doesn't make every other member look stale."""
    counts: Dict[date, int] = {}
    total = 0
    for d in sessions:
        if d is not None:
            counts[d] = counts.get(d, 0) + 1
            total += 1
    if not counts:
        return None
    shared = [d for d, n in counts.items() if n * 2 >= total]
    return max(shared) if shared else max(counts, key=lambda d: (counts[d], d))


def live_ranking(
    members: Sequence[str], start: Optional[date], quotes: Dict[str, object],
    closes: Dict[Tuple[str, date], float], splits: Dict[str, float],
    stored_last: Optional[Dict[str, Tuple[date, float]]] = None,
) -> Ranking:
    """End on each member's live quote. `start` None: the quote's own change
    on the day (1D), which needs no split guard: the provider's previous
    close already carries a split.

    A quote from a session other than the shared newest one counts as no
    current price, older (a ticker that stopped trading) or newer (ranked
    against the others it would mix two sessions).

    With a `start`, a member whose last stored close is older than the
    quote and more than 40% from it is not ranked (price_basis_unsure): a
    split after its last stored day isn't recorded yet, and its change would
    read as the split ratio."""
    r = Ranking(member_count=len(members), start=start, end_is_live=True)
    sessions = {s: quote_session(q) for s, q in quotes.items() if getattr(q, "price", None)}
    newest = newest_session(sessions.values())
    r.end_used = newest
    times = [float(q.as_of) for s, q in quotes.items() if sessions.get(s) == newest and getattr(q, "as_of", None)]
    r.quotes_as_of = datetime.fromtimestamp(max(times), tz=timezone.utc) if times else None
    stored_last = stored_last or {}
    small = small_companies(quotes)
    movers: List[Mover] = []
    for s in members:
        q = quotes.get(s)
        if q is None or newest is None or sessions.get(s) != newest:
            r.not_ranked.no_current_price += 1
            continue
        if s in small:
            r.not_ranked.not_large += 1
            continue
        price = float(q.price)
        if start is None:
            previous = price - float(getattr(q, "change", 0.0) or 0.0)
            if previous <= 0:
                r.not_ranked.no_start_close += 1
                continue
            movers.append(Mover(symbol=s, name=None, start_close=previous, end_close=price,
                                change_pct=price / previous - 1))
            continue
        first = closes.get((s, start))
        if first is None or first <= 0:
            r.not_ranked.no_start_close += 1
            continue
        last = stored_last.get(s)
        if last is not None and last[0] < newest and last[1] > 0 and abs(price / last[1] - 1) > SPLIT_GUARD:
            r.not_ranked.price_basis_unsure += 1
            continue
        adjusted_first = first / splits.get(s, 1.0)
        movers.append(Mover(symbol=s, name=None, start_close=adjusted_first, end_close=price,
                            change_pct=price / adjusted_first - 1))
    if r.not_ranked.price_basis_unsure:
        n = r.not_ranked.price_basis_unsure
        r.warnings.append(
            f"{n} member{'s' if n > 1 else ''} left out: {'their' if n > 1 else 'its'} latest price is more "
            "than 40% from the last stored close, so a split may not be stored yet."
        )
    _say_small(r, past=False)
    return _finish(r, movers)
