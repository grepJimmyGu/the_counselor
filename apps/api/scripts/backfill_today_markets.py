"""Load the stored daily history Market today's cards need (revamp E1).

For Jimmy to run. Nothing is written unless `--write` is given.

    cd apps/api
    DATABASE_URL=... FINANCIAL_MODELING_PREP_API_KEY=... ALPHA_VANTAGE_API_KEY=... \\
        python scripts/backfill_today_markets.py              # dry run: what would be added
    python scripts/backfill_today_markets.py --write          # add it
    python scripts/backfill_today_markets.py --only ^DJI,KBE  # some symbols only

What it loads (production on 2026-12-06):
  * Index levels from FMP's daily history, 11 years, so 10Y is covered:
    ^DJI, ^IXIC, ^RUT, ^VIX (nothing stored) and ^GSPC (stored from 2022-05-23).
    Asked for four years at a time; the dry run prints the earliest date FMP
    gives, which says whether FMP's plan reaches back 10 years.
  * Funds with no stored history, through the same Alpha Vantage path the
    app already uses (`PriceCacheService.ensure_history`): SOXQ, KBE, KRE,
    XBI, XOP, IGV, EFA, MDY; and EEM, whose stored prices stop on 2026-05-01.

Idempotent: a date already stored for a symbol is never written again, so a
partial run can be repeated. Index rows are tagged `source='backfill_today_markets'`.

Size: the dry run prints the rows it would add. The full set is about 14,000
index rows plus up to ~6,800 per fund. Over 10,000 rows, so check the
Postgres disk on Railway first (apps/api/CLAUDE.md trap 10).

After it has run, the daily refresh (revamp E1b, a separate PR) keeps these
symbols current. Until then they stay as loaded.
"""
from __future__ import annotations

import argparse
import asyncio
import logging
import os
import sys
from datetime import date, datetime, timedelta
from typing import Dict, List, Optional

_API_ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), os.pardir))
if _API_ROOT not in sys.path:
    sys.path.insert(0, _API_ROOT)

from sqlalchemy import func, select  # noqa: E402

from app.data.today_markets import NEEDS_BACKFILL_FUNDS, NEEDS_BACKFILL_INDEXES  # noqa: E402
from app.db.session import SessionLocal  # noqa: E402
from app.models.price_bar import PriceBar  # noqa: E402

logging.basicConfig(level=logging.INFO, format="%(message)s")
log = logging.getLogger("backfill_today_markets")

SOURCE = "backfill_today_markets"
YEARS = 11
CHUNK_YEARS = 4


def _stored_dates(db, symbol: str) -> set:
    return {r[0] for r in db.execute(select(PriceBar.trading_date).where(PriceBar.symbol == symbol)).all()}


def _span(db, symbol: str):
    return db.execute(
        select(func.count(), func.min(PriceBar.trading_date), func.max(PriceBar.trading_date))
        .where(PriceBar.symbol == symbol)
    ).one()


async def _fmp_history(symbol: str, years: int) -> List[dict]:
    """Daily rows from FMP, asked for CHUNK_YEARS at a time, one row per date."""
    from app.services.fmp_client import FMPClient

    fmp = FMPClient()
    today = date.today()
    start = today - timedelta(days=int(years * 365.25))
    by_date: Dict[str, dict] = {}
    while start <= today:
        end = min(today, start + timedelta(days=int(CHUNK_YEARS * 365.25)))
        rows = await fmp.get_historical_eod(symbol, start.isoformat(), end.isoformat()) or []
        log.info("  FMP %s %s..%s: %d rows", symbol, start, end, len(rows))
        for row in rows:
            by_date[str(row.get("date", ""))[:10]] = row
        start = end + timedelta(days=1)
    return [by_date[d] for d in sorted(by_date) if d]


def _index_bar(symbol: str, row: dict) -> Optional[PriceBar]:
    try:
        close = float(row["close"])
        return PriceBar(
            symbol=symbol,
            trading_date=datetime.strptime(str(row["date"])[:10], "%Y-%m-%d").date(),
            open=float(row.get("open", close)), high=float(row.get("high", close)),
            low=float(row.get("low", close)), close=close,
            # An index level has no dividends or splits.
            adjusted_close=close, volume=int(row.get("volume") or 0),
            dividend_amount=0.0, split_coefficient=1.0, source=SOURCE, fetched_at=datetime.utcnow(),
        )
    except (KeyError, TypeError, ValueError) as exc:
        log.warning("  skipping a malformed row %r (%r)", row, exc)
        return None


async def backfill_index(symbol: str, write: bool, years: int) -> int:
    rows = await _fmp_history(symbol, years)
    db = SessionLocal()
    try:
        stored = _stored_dates(db, symbol)
        bars = [b for b in (_index_bar(symbol, r) for r in rows) if b is not None and b.trading_date not in stored]
        first = rows[0]["date"][:10] if rows else None
        log.info("%s: FMP gives %d days from %s; %d stored; %d to add", symbol, len(rows), first, len(stored), len(bars))
        if write and bars:
            db.add_all(bars)
            db.commit()
            log.info("%s: added %d rows", symbol, len(bars))
        return len(bars)
    finally:
        db.close()


async def backfill_fund(symbol: str, write: bool, years: int) -> int:
    from app.services.alpha_vantage import AlphaVantageClient
    from app.services.price_cache_service import PriceCacheService

    client = AlphaVantageClient()
    db = SessionLocal()
    try:
        before = _span(db, symbol)
        if not write:
            bars = await client.fetch_daily_adjusted(symbol, outputsize="full")
            stored = _stored_dates(db, symbol)
            new = [b for b in bars if b["trading_date"] not in stored]
            first = min((b["trading_date"] for b in bars), default=None)
            log.info("%s: Alpha Vantage gives %d days from %s; %d stored (to %s); %d to add",
                     symbol, len(bars), first, before[0], before[2], len(new))
            return len(new)
        required_from = date.today() - timedelta(days=int(years * 365.25))
        await PriceCacheService(client).ensure_history(db, symbol, required_from, force=True)
        after = _span(db, symbol)
        log.info("%s: %d rows (%s..%s) -> %d rows (%s..%s)", symbol, before[0], before[1], before[2],
                 after[0], after[1], after[2])
        return after[0] - before[0]
    finally:
        db.close()


async def run(symbols: List[str], write: bool, years: int) -> int:
    total = 0
    for symbol in symbols:
        try:
            if symbol.startswith("^"):
                total += await backfill_index(symbol, write, years)
            else:
                total += await backfill_fund(symbol, write, years)
        except Exception:
            log.exception("%s failed; the others carry on", symbol)
    log.info("%s %d rows in all", "Added" if write else "Would add", total)
    return total


def main() -> None:
    parser = argparse.ArgumentParser(description="Load Market today's stored daily history")
    parser.add_argument("--write", action="store_true", help="Write the rows (default: dry run)")
    parser.add_argument("--only", help="Comma-separated symbols, from the lists above")
    parser.add_argument("--years", type=int, default=YEARS)
    args = parser.parse_args()
    symbols = NEEDS_BACKFILL_INDEXES + NEEDS_BACKFILL_FUNDS
    if args.only:
        wanted = [s.strip().upper() for s in args.only.split(",") if s.strip()]
        unknown = [s for s in wanted if s not in symbols]
        if unknown:
            parser.error(f"Not in this script's lists: {', '.join(unknown)}")
        symbols = wanted
    if not args.write:
        log.info("Dry run: nothing is written. Add --write to write.")
    asyncio.run(run(symbols, args.write, args.years))


if __name__ == "__main__":
    main()
