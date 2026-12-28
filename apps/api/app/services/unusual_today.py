"""Slice L2: "unusual today", computed once per symbol and session.

What is computed is exactly what the two routes return: the filings route's
response (`filings.to_response`) and the signal-scan route's response (through
its own cache, `signal_scan.cached_scan`). No new arithmetic. A row keeps both
responses whole, so the phone draws the mark and both cards from the row.

Which symbols (nothing is computed market-wide):

- the union of what the server stores per user: open trade plans, running or
  paused paper bots, open tracked positions, ticker-signal subscriptions,
  option plans from the last 60 days, the website's watchlist, and the
  watchlist the phone last sent to the agent's profile
  (`agent_profiles.watchlist`). That last one is real but frozen: only the
  Agent screen sent it, and that screen has not been reachable in the app
  since the two-tab change (#414, 2026-12-06), so it holds what each user
  had when they last opened Agent before then;
- plus SAMPLE_SYMBOLS, twenty well-known names for the samples Ask shows.

The server cannot see the phone's own watchlist (it is kept on the device,
`Watchlist.swift`) nor brokerage holdings (read live from SnapTrade on each
request, never stored). Those symbols are computed by
`POST /api/unusual-today` when the phone first asks, within a time budget,
and kept for that session (`origin="on_demand"`).
"""
from __future__ import annotations

import asyncio
import logging
import re
from dataclasses import dataclass
from datetime import date, datetime, timedelta
from typing import Any, Dict, Iterable, List, Optional, Sequence

from sqlalchemy import select, text
from sqlalchemy.orm import Session

from app.models.unusual_check import UnusualCheck

_log = logging.getLogger("livermore.unusual_today")

# Twenty well-known names, so Ask's samples have a real, dated answer.
SAMPLE_SYMBOLS = (
    "AAPL", "MSFT", "NVDA", "GOOGL", "AMZN", "META", "TSLA", "AVGO", "JPM", "LLY",
    "V", "XOM", "UNH", "MA", "COST", "HD", "PG", "JNJ", "ORCL", "NFLX",
)
OPTION_PLAN_DAYS = 60
KEEP_DAYS = 10          # rows older than this many calendar days are deleted by the job
_US_SYMBOL = re.compile(r"^[A-Z][A-Z0-9]{0,6}(?:\.[A-Z])?$")


def _session_local():
    from app.db.session import SessionLocal
    return SessionLocal


def us_symbol(symbol: Any) -> Optional[str]:
    if not isinstance(symbol, str):
        return None
    sym = symbol.strip().upper()
    return sym if _US_SYMBOL.match(sym) else None


# ── which symbols ────────────────────────────────────────────────────────────


_SOURCES = {
    "trade_plans": "SELECT DISTINCT symbol FROM trade_plans WHERE state <> 'closed'",
    "paper_bots": "SELECT DISTINCT symbol FROM paper_bots WHERE status IN ('running', 'paused')",
    "position_states": "SELECT DISTINCT symbol FROM position_states WHERE is_open = :yes",
    "ticker_signal_subscriptions": "SELECT DISTINCT symbol FROM ticker_signal_subscriptions",
    "option_plans": "SELECT DISTINCT symbol FROM option_plans WHERE as_of >= :since",
    "user_watchlists": "SELECT DISTINCT symbol FROM user_watchlists",
    # A JSON list per user, not a symbol column: flattened below.
    "agent_profiles": "SELECT watchlist FROM agent_profiles",
}


_JSON_LISTS = {"agent_profiles"}


def _flatten(rows: Sequence[Any]) -> List[Any]:
    """Symbols from JSON lists (SQLite hands a JSON column to text() as a string)."""
    import json

    out: List[Any] = []
    for row in rows:
        if isinstance(row, str):
            try:
                row = json.loads(row)
            except ValueError:
                continue
        if isinstance(row, list):
            out.extend(row)
    return out


def followed_symbols(today: date) -> Dict[str, List[str]]:
    """{source: symbols} from every per-user table the server keeps. Each
    query has its own session: a missing table (or any failure) costs that
    source only, never the others (a failed statement aborts a Postgres
    transaction)."""
    out: Dict[str, List[str]] = {}
    params = {"yes": True, "since": today - timedelta(days=OPTION_PLAN_DAYS)}
    for name, sql in _SOURCES.items():
        try:
            with _session_local()() as db:
                rows = db.execute(text(sql), params).scalars().all()
                if name in _JSON_LISTS:
                    rows = _flatten(rows)
        except Exception as exc:  # noqa: BLE001
            _log.warning("unusual_today: could not read %s (%s)", name, type(exc).__name__)
            continue
        out[name] = sorted({s for s in (us_symbol(r) for r in rows) if s})
    return out


def symbols_to_check(today: date) -> List[str]:
    found = followed_symbols(today)
    union = set(SAMPLE_SYMBOLS)
    for symbols in found.values():
        union.update(symbols)
    return sorted(union)


# ── one symbol ───────────────────────────────────────────────────────────────


@dataclass
class Computed:
    symbol: str
    session_date: date
    finding: Optional[dict]
    finding_note: Optional[str]
    finding_unusual: Optional[bool]
    scan: Optional[dict]
    scan_unusual: Optional[bool]
    scan_as_of: Optional[date]
    complete: bool
    topped_up: bool = False


NO_SEC_DATA = "The SEC has no quarterly filing data for this stock."
SEC_UNREACHABLE = "The SEC's filing data wasn't reachable."


async def _finding(symbol: str):
    """(response, note, final): the filings route's answer, or why there is none."""
    from app.api.routes.filings import to_response
    from app.services import sec_company_facts
    from app.services.filing_financials import NoQuarterlyData

    try:
        return to_response(await sec_company_facts.filing_analysis(symbol)), None, True
    except (sec_company_facts.UnknownTicker, NoQuarterlyData):
        return None, NO_SEC_DATA, True
    except sec_company_facts.SecUnavailable:
        return None, SEC_UNREACHABLE, False


def _scan_sync(symbol: str):
    from app.api.routes.signal_scan import cached_scan

    with _session_local()() as db:
        return cached_scan(db, symbol)


async def _top_up(symbol: str, session: date) -> bool:
    """Bring the stored bars up to `session` before the scan (one provider call
    when behind, none when current; never raises). True when it asked the
    provider."""
    from app.services.market_data import MarketDataService
    from app.services.paper_bots import latest_bar_date

    with _session_local()() as db:
        latest = latest_bar_date(db, symbol)
        if latest is not None and latest >= session:
            return False
        await MarketDataService().ensure_last_close(db, symbol)
        return True


async def compute(symbol: str, session: date, top_up: bool) -> Computed:
    """Both route responses for one symbol. Raises only on a bug: a stock
    with no filings or no history is a row that says so."""
    topped_up = bool(await _top_up(symbol, session)) if top_up else False
    (finding, note, final), scan = await asyncio.gather(
        _finding(symbol), asyncio.to_thread(_scan_sync, symbol))
    scan_ok = scan.status == "ok" and scan.as_of is not None
    return Computed(
        symbol=symbol, session_date=session,
        finding=finding.model_dump(mode="json") if finding is not None else None,
        finding_note=note,
        finding_unusual=(finding.lead is not None) if finding is not None else None,
        scan=scan.model_dump(mode="json"),
        scan_unusual=bool(scan.items) if scan_ok else None,
        scan_as_of=scan.as_of,
        # Nothing more will come for this session: the scan reached the
        # session's bar (or cannot run at all) and the SEC answered.
        complete=final and (not scan_ok or scan.as_of >= session),
        topped_up=topped_up,
    )


# ── writing and reading ──────────────────────────────────────────────────────


def upsert(computed: Computed, origin: str, dialect: str, now: Optional[datetime] = None,
           returning: bool = True):
    """INSERT the row, or on (symbol, session_date) UPDATE it only while the
    stored row is incomplete. RETURNING id names the row written: none comes
    back when a complete row was left alone."""
    if dialect == "postgresql":
        from sqlalchemy.dialects.postgresql import insert
    else:
        from sqlalchemy.dialects.sqlite import insert
    values = dict(
        symbol=computed.symbol, session_date=computed.session_date, origin=origin,
        complete=computed.complete, finding=computed.finding, finding_note=computed.finding_note,
        finding_unusual=computed.finding_unusual, scan=computed.scan, scan_unusual=computed.scan_unusual,
        scan_as_of=computed.scan_as_of, computed_at=now or datetime.utcnow(),
    )
    stmt = insert(UnusualCheck).values(**values)
    stmt = stmt.on_conflict_do_update(
        index_elements=["symbol", "session_date"],
        set_={k: stmt.excluded[k] for k in values if k not in ("symbol", "session_date")},
        where=UnusualCheck.complete.is_(False),
    )
    return stmt.returning(UnusualCheck.id) if returning else stmt


def write(db: Session, computed: Computed, origin: str, now: Optional[datetime] = None) -> bool:
    """Insert the row, or replace an incomplete one; a complete row is never
    replaced. True when a row was written. Safe when two processes write the
    same (symbol, session) at once.

    Run at Core level (`db.connection()`), not through `Session.execute`: an
    insert of an ORM model through the session takes SQLAlchemy's ORM bulk
    path, whose result is not the driver's. Counted from the rows RETURNING
    gives: none comes back when the complete row was left alone. (At 4ca970b
    this returned `bool(result.rowcount)` from the ORM path, and the Postgres
    smoke test showed it True on a complete row.)"""
    result = db.connection().execute(upsert(computed, origin, db.get_bind().dialect.name, now))
    written = result.first() is not None
    db.commit()
    return written


def complete_symbols(db: Session, session: date) -> set:
    rows = db.execute(select(UnusualCheck.symbol).where(
        UnusualCheck.session_date == session, UnusualCheck.complete.is_(True))).scalars().all()
    return set(rows)


def latest_rows(db: Session, symbols: Sequence[str], since: date, through: date) -> Dict[str, UnusualCheck]:
    """The newest row per symbol with a session in [since, through]."""
    rows = db.execute(
        select(UnusualCheck).where(UnusualCheck.symbol.in_(list(symbols)),
                                   UnusualCheck.session_date >= since, UnusualCheck.session_date <= through)
        .order_by(UnusualCheck.session_date)
    ).scalars().all()
    out: Dict[str, UnusualCheck] = {}
    for row in rows:
        out[row.symbol] = row
    return out


def prune(db: Session, session: date) -> int:
    """Delete rows more than KEEP_DAYS calendar days older than `session`."""
    cutoff = session - timedelta(days=KEEP_DAYS)
    deleted = db.query(UnusualCheck).filter(UnusualCheck.session_date < cutoff).delete(synchronize_session=False)
    db.commit()
    return int(deleted or 0)


def labels(row: UnusualCheck) -> Dict[str, Any]:
    """The short facts Today's mark needs: what is unusual, named as the
    routes name it."""
    lead = (row.finding or {}).get("lead") if row.finding else None
    items = (row.scan or {}).get("items") or []
    return {"finding_label": lead.get("label") if lead else None,
            "scan_labels": [i.get("label") for i in items if i.get("label")]}


def unusual(row: UnusualCheck) -> bool:
    return bool(row.finding_unusual) or bool(row.scan_unusual)


def iter_chunks(items: Sequence[str], size: int) -> Iterable[Sequence[str]]:
    for i in range(0, len(items), size):
        yield items[i:i + size]
