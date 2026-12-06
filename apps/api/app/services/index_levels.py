"""Index levels beyond ^GSPC, kept current every trading day (revamp E1b).

Market today shows the Dow (^DJI), Nasdaq Composite (^IXIC), Russell 2000
(^RUT) and VIX (^VIX) at their index levels. Their history was loaded once by
scripts/backfill_today_markets.py; this keeps it current from the same FMP
daily history the ^GSPC refresh uses.

Two things differ from the ^GSPC refresh, on purpose:

* Insert only (ON CONFLICT DO NOTHING). The ^GSPC refresh deletes its last
  30 days and writes them again; here a stored day is never rewritten, so the
  rows the backfill loaded and the planning session checked stay as checked.
  The job runs at 17:40 New York time, after the close, so the day it adds
  is final.
* Only market sessions are written. FMP returned rows the market never
  traded for these symbols (production, 2026-12-06): ^RUT a Saturday
  (2025-04-26), ^VIX 23 market holidays. A row is written only on a weekday
  that ^GSPC also has stored; ^GSPC is refreshed first in the same job, and a
  day it doesn't have yet is simply picked up the next run.

Rows are tagged `source='fmp_index'`, as the ^GSPC refresh tags its own.
"""
from __future__ import annotations

import logging
from datetime import date, datetime, timedelta
from typing import Callable, Dict, Iterable, List, Optional, Sequence, Set, Tuple

from sqlalchemy import func, select
from sqlalchemy.orm import Session

from app.models.price_bar import PriceBar
from app.services.fmp_client import FMPError

logger = logging.getLogger("livermore.index_levels")

SYMBOLS = ["^DJI", "^IXIC", "^RUT", "^VIX"]
CALENDAR_SYMBOL = "^GSPC"
SOURCE = "fmp_index"
WINDOW_DAYS = 30


def split_sessions(days: Iterable[date], sessions: Optional[Set[date]]) -> Tuple[List[date], List[date], List[date]]:
    """(kept, weekend, not a session). With `sessions` None only weekends are
    dropped (the calendar symbol itself)."""
    kept: List[date] = []
    weekend: List[date] = []
    off: List[date] = []
    for d in days:
        if d.weekday() >= 5:
            weekend.append(d)
        elif sessions is not None and d not in sessions:
            off.append(d)
        else:
            kept.append(d)
    return kept, weekend, off


def insert_only(db: Session, values: Sequence[dict]) -> int:
    """INSERT ... ON CONFLICT (symbol, trading_date) DO NOTHING. Returns the
    rows actually added."""
    if not values:
        return 0
    if db.get_bind().dialect.name == "postgresql":
        from sqlalchemy.dialects.postgresql import insert
    else:
        from sqlalchemy.dialects.sqlite import insert
    symbols = sorted({v["symbol"] for v in values})
    before = db.execute(select(func.count()).select_from(PriceBar).where(PriceBar.symbol.in_(symbols))).scalar()
    for i in range(0, len(values), 500):
        db.execute(insert(PriceBar).values(list(values[i:i + 500]))
                   .on_conflict_do_nothing(index_elements=["symbol", "trading_date"]))
    db.commit()
    after = db.execute(select(func.count()).select_from(PriceBar).where(PriceBar.symbol.in_(symbols))).scalar()
    return after - before


def start_for(latest: Optional[date], today: date) -> date:
    """The last 30 days, or from the last stored day when that is older (so
    a quiet stretch leaves no hole), as the ^GSPC refresh does."""
    window = today - timedelta(days=WINDOW_DAYS)
    return window if latest is None or latest >= window else latest


def _row(symbol: str, raw: dict, now: datetime) -> Optional[dict]:
    try:
        close = float(raw["close"])
        return {
            "symbol": symbol,
            "trading_date": datetime.strptime(str(raw["date"])[:10], "%Y-%m-%d").date(),
            "open": float(raw.get("open", close)), "high": float(raw.get("high", close)),
            "low": float(raw.get("low", close)), "close": close,
            # An index level has no dividends or splits.
            "adjusted_close": close, "volume": int(raw.get("volume") or 0),
            "dividend_amount": 0.0, "split_coefficient": 1.0, "source": SOURCE, "fetched_at": now,
        }
    except (KeyError, TypeError, ValueError):
        return None


async def refresh(fmp, session_factory: Callable[[], Session], today: date) -> Dict[str, int]:
    """Add each symbol's missing sessions. Returns rows added per symbol. One
    symbol failing doesn't stop the others. No session is held while FMP
    answers."""
    db = session_factory()
    try:
        latest = dict(db.execute(
            select(PriceBar.symbol, func.max(PriceBar.trading_date))
            .where(PriceBar.symbol.in_(SYMBOLS)).group_by(PriceBar.symbol)).all())
        earliest = min(start_for(latest.get(s), today) for s in SYMBOLS)
        sessions = {r[0] for r in db.execute(
            select(PriceBar.trading_date).where(PriceBar.symbol == CALENDAR_SYMBOL,
                                                PriceBar.trading_date >= earliest)).all()}
    finally:
        db.close()

    added: Dict[str, int] = {}
    for symbol in SYMBOLS:
        try:
            start = start_for(latest.get(symbol), today)
            raw = await fmp.get_historical_eod(symbol, start.isoformat(), today.isoformat()) or []
            now = datetime.utcnow()
            rows = [r for r in (_row(symbol, x, now) for x in raw) if r is not None]
            kept, weekend, off = split_sessions([r["trading_date"] for r in rows], sessions)
            keep = set(kept)
            db = session_factory()
            try:
                added[symbol] = insert_only(db, [r for r in rows if r["trading_date"] in keep])
            finally:
                db.close()
            logger.info("index levels: %s from %s: %d rows, %d added, %d weekend and %d non-session "
                        "rows skipped", symbol, start, len(rows), added[symbol], len(weekend), len(off))
        except Exception as exc:
            # Not the exception's text for anything but our own FMP errors: an
            # HTTP error's text carries the request URL, and with it the key.
            what = f"{type(exc).__name__}: {exc}" if isinstance(exc, FMPError) else type(exc).__name__
            logger.error("index levels: %s refresh failed: %s", symbol, what)
    return added
