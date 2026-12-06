"""Load the stored daily history Market today's cards need (revamp E1).

Nothing is written unless `--write` is given. The dry run fetches from the
providers, checks what came back, compares it with what is stored, and prints
what a write would insert.

Usage (run from `apps/api/` on the merged main, so `app/` is on the import path):

    cd apps/api
    # The Postgres service's public URL: the_counselor's own DATABASE_URL is
    # postgres.railway.internal, which can't be reached from a Mac.
    DATABASE_URL=$(railway variables --service Postgres --json | jq -r '.DATABASE_PUBLIC_URL') \\
        FINANCIAL_MODELING_PREP_API_KEY=$(railway variables --service the_counselor --json | jq -r '.FINANCIAL_MODELING_PREP_API_KEY') \\
        ALPHA_VANTAGE_API_KEY=$(railway variables --service the_counselor --json | jq -r '.ALPHA_VANTAGE_API_KEY') \\
        python scripts/backfill_today_markets.py                          # dry run, every symbol
    python scripts/backfill_today_markets.py --symbols ^DJI               # dry run, one symbol
    python scripts/backfill_today_markets.py --symbols ^DJI --write       # write it
    python scripts/backfill_today_markets.py --write                      # write the rest

What it loads (production on 2026-12-06):
  * Index levels from FMP's daily history, 11 years so 10Y is covered, asked
    for four years at a time: ^GSPC (stored from 2022-05-23 only), ^DJI,
    ^IXIC, ^RUT, ^VIX (nothing stored).
  * Funds from Alpha Vantage's full daily history: SOXQ, KBE, KRE, XBI, XOP,
    IGV, EFA, MDY (nothing stored) and EEM (stored prices stop 2026-05-01).

Rows that are never written, and are listed (not a failure):
    - any row dated on a Saturday or Sunday;
    - for an index other than ^GSPC, any row on a date ^GSPC's provider rows
      in the same run don't have: FMP returned ^VIX rows on 23 market
      holidays and a ^RUT row on a Saturday (2026-12-06). ^GSPC's rows are
      fetched for this even when ^GSPC itself isn't being written.
The checks below run on the rows that are kept.

Per symbol it prints: rows the provider returned, their first and last date,
rows already stored, rows a write would insert, and these checks:
  FAIL (the exit code is 1, and `--write` skips that symbol):
    - duplicate dates in the provider's answer (with the rows sorted, this is
      also the check that dates strictly increase);
    - a gap of more than 4 weekdays between two dates, unless every missing
      weekday is a known market closure (KNOWN_CLOSURES);
    - a close at or below zero;
    - high below low, or a close outside [low, high];
    - where rows are already stored: a stored close differing from the
      provider's by more than 0.1% on the same date.
  LISTED, not failing (they happen: VIX doubled in a day in 2018 and 2024):
    - one-day moves over 20% for an index, over 40% for a fund;
    - the overlap with stored rows: how many dates, how many differ at all,
      and the largest difference.

`--write` inserts only (INSERT ... ON CONFLICT DO NOTHING): a date already
stored is never updated or deleted. Afterwards it prints the stored count
before and after for each symbol.

Source tags:
  * index rows: `source='backfill_today_markets'`, as backfill_gspc.py tags its own.
  * fund rows: `source='alpha_vantage'`, the tag every other Alpha Vantage
    row carries. price_basis_service keeps adjusted closes on one basis only
    for rows with that tag, and leaves other sources' rows alone; a fund row
    tagged otherwise would keep a stale adjusted close for good.

Size: about 14,000 index rows and up to ~6,800 per fund, over the 10,000 of
apps/api/CLAUDE.md trap 10, so check the Postgres disk on Railway first.

After it has run, the daily refresh (revamp E1b) keeps these symbols current.
"""
from __future__ import annotations

import argparse
import asyncio
import logging
import os
import sys
from collections import Counter
from dataclasses import dataclass, field
from datetime import date, datetime, timedelta
from typing import Dict, List, Optional, Sequence, Set, Tuple

_API_ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), os.pardir))
if _API_ROOT not in sys.path:
    sys.path.insert(0, _API_ROOT)

from sqlalchemy import func, select  # noqa: E402

from app.data.today_markets import NEEDS_BACKFILL_FUNDS, NEEDS_BACKFILL_INDEXES  # noqa: E402
from app.db.session import SessionLocal  # noqa: E402
from app.models.price_bar import PriceBar  # noqa: E402
from app.services.index_levels import CALENDAR_SYMBOL, split_sessions  # noqa: E402

logging.basicConfig(level=logging.INFO, format="%(message)s")
# httpx logs every request's URL at INFO, and the providers' URLs carry the
# API key: keep those loggers quiet so nothing secret reaches the terminal.
for _noisy in ("httpx", "httpcore"):
    logging.getLogger(_noisy).setLevel(logging.WARNING)
log = logging.getLogger("backfill_today_markets")

INDEX_SOURCE = "backfill_today_markets"
FUND_SOURCE = "alpha_vantage"
YEARS = 11
CHUNK_YEARS = 4
MAX_GAP_WEEKDAYS = 4
MOVE_LIMIT = {"index": 0.20, "fund": 0.40}
OVERLAP_FAIL = 0.001  # 0.1%
INSERT_CHUNK = 500

# Weekdays the US market was closed besides the regular holidays, where a gap
# can run longer than usual.
KNOWN_CLOSURES = {
    date(2001, 9, 11), date(2001, 9, 12), date(2001, 9, 13), date(2001, 9, 14),  # September 11
    date(2004, 6, 11),   # President Reagan
    date(2007, 1, 2),    # President Ford
    date(2012, 10, 29), date(2012, 10, 30),  # Hurricane Sandy
    date(2018, 12, 5),   # President G.H.W. Bush
    date(2025, 1, 9),    # President Carter
}


@dataclass
class Row:
    day: date
    open: float
    high: float
    low: float
    close: float
    adjusted_close: float
    volume: int
    dividend: float = 0.0
    split: float = 1.0


@dataclass
class Report:
    symbol: str
    kind: str
    returned: int = 0
    first: Optional[date] = None
    last: Optional[date] = None
    stored: int = 0
    to_insert: int = 0
    weekend: List[date] = field(default_factory=list)
    not_session: List[date] = field(default_factory=list)
    failures: List[str] = field(default_factory=list)
    listed: List[str] = field(default_factory=list)
    rows: List[Row] = field(default_factory=list)

    @property
    def ok(self) -> bool:
        return not self.failures


# ── fetching ─────────────────────────────────────────────────────────────────


async def fetch_index(symbol: str, years: int) -> List[Row]:
    """FMP's daily rows, four years per request, every row kept (duplicates
    are a finding, not something to hide)."""
    from app.services.fmp_client import FMPClient

    fmp = FMPClient()
    today = date.today()
    start = today - timedelta(days=int(years * 365.25))
    out: List[Row] = []
    while start <= today:
        end = min(today, start + timedelta(days=int(CHUNK_YEARS * 365.25)))
        raw = await fmp.get_historical_eod(symbol, start.isoformat(), end.isoformat()) or []
        for r in raw:
            close = float(r["close"])
            out.append(Row(day=datetime.strptime(str(r["date"])[:10], "%Y-%m-%d").date(),
                           open=float(r.get("open", close)), high=float(r.get("high", close)),
                           low=float(r.get("low", close)), close=close, adjusted_close=close,
                           volume=int(r.get("volume") or 0)))
        start = end + timedelta(days=1)
    return sorted(out, key=lambda r: r.day)


async def fetch_fund(symbol: str) -> List[Row]:
    from app.services.alpha_vantage import AlphaVantageClient

    bars = await AlphaVantageClient().fetch_daily_adjusted(symbol, outputsize="full")
    return sorted((Row(day=b["trading_date"], open=b["open"], high=b["high"], low=b["low"],
                       close=b["close"], adjusted_close=b["adjusted_close"], volume=b["volume"],
                       dividend=b.get("dividend_amount", 0.0), split=b.get("split_coefficient", 1.0))
                   for b in bars), key=lambda r: r.day)


def describe(exc: Exception) -> str:
    """What may be printed about a failure: our provider errors' own
    messages, otherwise only the exception's type name."""
    from app.services.alpha_vantage import AlphaVantageError
    from app.services.fmp_client import FMPError

    if isinstance(exc, (FMPError, AlphaVantageError)):
        return f"{type(exc).__name__}: {exc}"
    return type(exc).__name__


# ── checks ───────────────────────────────────────────────────────────────────


def missing_weekdays(after: date, before: date) -> List[date]:
    out, day = [], after + timedelta(days=1)
    while day < before:
        if day.weekday() < 5:
            out.append(day)
        day += timedelta(days=1)
    return out


def check(report: Report, rows: Sequence[Row], stored: Dict[date, float]) -> None:
    seen = Counter(r.day for r in rows)
    dupes = sorted(d for d, n in seen.items() if n > 1)
    if dupes:
        report.failures.append(f"{len(dupes)} duplicate date(s): {', '.join(d.isoformat() for d in dupes[:10])}")
    for a, b in zip(rows, rows[1:]):
        if b.day <= a.day:
            continue  # a duplicate, reported above
        gap = [d for d in missing_weekdays(a.day, b.day) if d not in KNOWN_CLOSURES]
        if len(gap) > MAX_GAP_WEEKDAYS:
            report.failures.append(f"gap of {len(gap)} weekdays between {a.day} and {b.day}")
        if a.close > 0:
            move = b.close / a.close - 1
            if abs(move) > MOVE_LIMIT[report.kind] and b.split == 1.0:
                report.listed.append(f"move {move:+.1%} on {b.day} ({a.close:g} -> {b.close:g})")
    for r in rows:
        if r.close <= 0:
            report.failures.append(f"close {r.close:g} on {r.day}")
        if r.high < r.low:
            report.failures.append(f"high {r.high:g} below low {r.low:g} on {r.day}")
        elif not (r.low <= r.close <= r.high):
            report.failures.append(f"close {r.close:g} outside [{r.low:g}, {r.high:g}] on {r.day}")
    overlap = [(r.day, stored[r.day], r.close) for r in rows if r.day in stored]
    if overlap:
        diffs = [(abs(s - p), abs(s - p) / s if s else 0.0, d, s, p) for d, s, p in overlap]
        differing = [x for x in diffs if x[0] > 0]
        worst = max(diffs, key=lambda x: x[1])
        report.listed.append(
            f"overlap with stored rows: {len(overlap)} dates, {len(differing)} differ; largest difference "
            f"{worst[0]:.4f} ({worst[1]:.4%}) on {worst[2]} (stored {worst[3]:g}, provider {worst[4]:g})"
        )
        bad = [x for x in diffs if x[1] > OVERLAP_FAIL]
        if bad:
            report.failures.append(f"{len(bad)} stored close(s) differ from the provider by more than "
                                   f"{OVERLAP_FAIL:.1%}")


# ── storing ──────────────────────────────────────────────────────────────────


def stored_closes(db, symbol: str) -> Dict[date, float]:
    return {r[0]: r[1] for r in db.execute(
        select(PriceBar.trading_date, PriceBar.close).where(PriceBar.symbol == symbol)).all()}


def insert_only(db, symbol: str, rows: Sequence[Row], source: str) -> None:
    """INSERT ... ON CONFLICT DO NOTHING on (symbol, trading_date)."""
    dialect = db.get_bind().dialect.name
    if dialect == "postgresql":
        from sqlalchemy.dialects.postgresql import insert
    else:
        from sqlalchemy.dialects.sqlite import insert
    now = datetime.utcnow()
    values = [{"symbol": symbol, "trading_date": r.day, "open": r.open, "high": r.high, "low": r.low,
               "close": r.close, "adjusted_close": r.adjusted_close, "volume": r.volume,
               "dividend_amount": r.dividend, "split_coefficient": r.split, "source": source,
               "fetched_at": now} for r in rows]
    for i in range(0, len(values), INSERT_CHUNK):
        stmt = insert(PriceBar).values(values[i:i + INSERT_CHUNK])
        db.execute(stmt.on_conflict_do_nothing(index_elements=["symbol", "trading_date"]))
    db.commit()


def count(db, symbol: str) -> int:
    return db.execute(select(func.count()).select_from(PriceBar).where(PriceBar.symbol == symbol)).scalar()


# ── running ──────────────────────────────────────────────────────────────────


def _fetchers(years: int, fetchers=None):
    return fetchers or {"index": lambda s: fetch_index(s, years), "fund": fetch_fund}


async def run_symbol(symbol: str, write: bool, years: int, fetchers=None,
                     sessions: Optional[Set[date]] = None) -> Report:
    """`sessions`: the calendar an index other than ^GSPC is held to."""
    kind = "index" if symbol.startswith("^") else "fund"
    report = Report(symbol=symbol, kind=kind)
    fetched = await _fetchers(years, fetchers)[kind](symbol)
    report.returned = len(fetched)
    held_to = sessions if kind == "index" and symbol != CALENDAR_SYMBOL else None
    _, report.weekend, report.not_session = split_sessions([r.day for r in fetched], held_to)
    dropped = set(report.weekend) | set(report.not_session)
    rows = [r for r in fetched if r.day not in dropped]
    if rows:
        report.first, report.last = rows[0].day, rows[-1].day
    elif fetched:
        report.failures.append("no rows left once weekend and non-session rows are dropped")
    else:
        report.failures.append("the provider returned no rows")
    db = SessionLocal()
    try:
        stored = stored_closes(db, symbol)
        report.stored = len(stored)
        check(report, rows, stored)
        new = {r.day: r for r in rows if r.day not in stored}
        report.to_insert = len(new)
        report.rows = rows
        print_report(report)
        if write:
            if not report.ok:
                log.info("  NOT WRITTEN: a check failed")
            elif new:
                before = count(db, symbol)
                insert_only(db, symbol, list(new.values()), INDEX_SOURCE if kind == "index" else FUND_SOURCE)
                after = count(db, symbol)
                log.info("  written: stored rows %d -> %d (inserted %d)", before, after, after - before)
            else:
                log.info("  nothing to write")
    finally:
        db.close()
    return report


def print_report(r: Report) -> None:
    log.info("%s (%s): provider %d rows, %s..%s; stored %d; would insert %d; checks %s",
             r.symbol, r.kind, r.returned, r.first, r.last, r.stored, r.to_insert,
             "PASS" if r.ok else "FAIL")
    for label, days in (("weekend", r.weekend), ("not a session (no ^GSPC row that day)", r.not_session)):
        if days:
            shown = ", ".join(d.isoformat() for d in days[:25]) + (" ..." if len(days) > 25 else "")
            log.info("  skip  %d row(s) %s, never written: %s", len(days), label, shown)
    for f in r.failures:
        log.info("  FAIL  %s", f)
    for item in r.listed:
        log.info("  note  %s", item)


async def run(symbols: Sequence[str], write: bool, years: int, fetchers=None) -> List[Report]:
    reports: List[Report] = []
    sessions: Optional[Set[date]] = None
    calendar_error: Optional[str] = None
    if any(s.startswith("^") and s != CALENDAR_SYMBOL for s in symbols):
        try:
            calendar_rows = await _fetchers(years, fetchers)["index"](CALENDAR_SYMBOL)
            sessions = {r.day for r in calendar_rows if r.day.weekday() < 5}
        except Exception as exc:
            calendar_error = describe(exc)
        if not sessions:
            calendar_error = calendar_error or "no rows"
            log.info("Sessions: couldn't fetch %s's dates (%s)", CALENDAR_SYMBOL, calendar_error)
        else:
            log.info("Sessions: %d %s dates from the provider, %s..%s", len(sessions), CALENDAR_SYMBOL,
                     min(sessions), max(sessions))
    for symbol in symbols:
        if calendar_error and symbol.startswith("^") and symbol != CALENDAR_SYMBOL:
            reports.append(Report(symbol=symbol, kind="index", failures=[
                f"not checked: {CALENDAR_SYMBOL}'s dates, which sessions are judged by, couldn't be "
                f"fetched ({calendar_error})"]))
            log.info("%s: not checked, %s's dates couldn't be fetched", symbol, CALENDAR_SYMBOL)
            continue
        try:
            reports.append(await run_symbol(symbol, write, years, fetchers, sessions))
        except Exception as exc:
            # Never the exception's text, repr or traceback: an HTTP error's
            # text holds the request URL, and with it the provider key. Our
            # own provider errors carry only messages we wrote.
            what = describe(exc)
            log.info("%s: failed (%s); the others carry on", symbol, what)
            reports.append(Report(symbol=symbol, kind="?", failures=[f"error: {what}"]))
    failed = [r.symbol for r in reports if not r.ok]
    log.info("%d symbols, %d rows %s; %s", len(reports), sum(r.to_insert for r in reports),
             "to insert (only those that passed were written)" if write else "would be inserted",
             f"checks FAILED for {', '.join(failed)}" if failed else "all checks passed")
    return reports


def main(argv: Optional[Sequence[str]] = None) -> int:
    parser = argparse.ArgumentParser(description="Load Market today's stored daily history")
    parser.add_argument("--write", action="store_true", help="Insert the rows (default: dry run)")
    parser.add_argument("--symbols", "--only", dest="symbols", help="Comma-separated symbols from the lists above")
    parser.add_argument("--years", type=int, default=YEARS)
    args = parser.parse_args(argv)
    symbols = NEEDS_BACKFILL_INDEXES + NEEDS_BACKFILL_FUNDS
    if args.symbols:
        wanted = [s.strip().upper() for s in args.symbols.split(",") if s.strip()]
        unknown = [s for s in wanted if s not in symbols]
        if unknown:
            parser.error(f"Not in this script's lists: {', '.join(unknown)}")
        symbols = wanted
    log.info("%s: %s", "WRITE" if args.write else "Dry run, nothing is written", ", ".join(symbols))
    reports = asyncio.run(run(symbols, args.write, args.years))
    return 0 if all(r.ok for r in reports) else 1


if __name__ == "__main__":
    sys.exit(main())
