"""Slice L2: `POST /api/unusual-today`, the stored "unusual today" rows for a
list of symbols.

POST, not GET, because it may write: a symbol with no row (the nightly job
cannot see the phone's own watchlist or brokerage holdings) is computed now,
for at most ON_DEMAND_MAX symbols a request and within ON_DEMAND_SECONDS, and
the result is kept for that session. A symbol still being computed when the
budget ends finishes in the background and is stored; this answer says
"Checked after today's close." for it. On-demand work reads stored bars only:
no provider call is made from this route.

A row from the session before the latest is served while the evening's run
has not reached the stock (between the 4 pm close and the 18:45 run, or a
stock it skipped), with its own session date.

Sign-in not required: the rows do not depend on a user, and Today works
signed out. No database connection is held while waiting (trap 13).
"""
from __future__ import annotations

import asyncio
import logging
from datetime import timedelta
from typing import List

from fastapi import APIRouter, HTTPException

from app.data.russell3000_sectors import RUSSELL3000_SECTORS
from app.data.sp500_tickers import SP500_TICKERS
from app.schemas.unusual_today import UnusualTodayRequest, UnusualTodayRow, UnusualTodayView
from app.services import unusual_today as svc
from app.services.market_calendar import is_trading_day

router = APIRouter(prefix="/api/unusual-today", tags=["unusual-today"])
_log = logging.getLogger("livermore.unusual_today")

ON_DEMAND_MAX = 10
ON_DEMAND_SECONDS = 5.0
NOT_CHECKED = "Checked after today's close."
NOT_COVERED = "Livermore doesn't check this stock."


def _now():
    from datetime import datetime, timezone
    return datetime.now(timezone.utc)


def _row(row, detail: bool) -> UnusualTodayRow:
    facts = svc.labels(row)
    return UnusualTodayRow(
        symbol=row.symbol, status="checked", session_date=row.session_date, checked_at=row.computed_at,
        unusual=svc.unusual(row), finding_unusual=row.finding_unusual, finding_label=facts["finding_label"],
        finding_note=row.finding_note, scan_unusual=row.scan_unusual, scan_labels=facts["scan_labels"],
        scan_as_of=row.scan_as_of,
        finding=row.finding if detail else None, scan=row.scan if detail else None,
    )


async def _compute_and_store(symbol: str, session) -> None:
    computed = await svc.compute(symbol, session, top_up=False)
    with svc._session_local()() as db:
        svc.write(db, computed, "on_demand")


def _log_failure(task: "asyncio.Task") -> None:
    if not task.cancelled() and task.exception() is not None:
        exc = task.exception()
        _log.warning("unusual today on demand failed (%s: %s)", type(exc).__name__, str(exc)[:200])


@router.post("", response_model=UnusualTodayView)
async def unusual_today(body: UnusualTodayRequest) -> UnusualTodayView:
    from app.services.price_data_service import last_completed_session

    symbols: List[str] = []
    for raw in body.symbols:
        sym = svc.us_symbol(raw)
        if sym is None:
            raise HTTPException(status_code=422, detail=f"Not a US ticker: {raw!r}")
        if sym not in symbols:
            symbols.append(sym)
    session = last_completed_session(_now())
    # The session before the latest: the newest row may be from it.
    before = session - timedelta(days=1)
    while not is_trading_day(before):
        before -= timedelta(days=1)

    with svc._session_local()() as db:
        rows = svc.latest_rows(db, symbols, before, session)

    known = set(SP500_TICKERS) | set(RUSSELL3000_SECTORS)
    missing = [s for s in symbols if s not in rows and s in known][:ON_DEMAND_MAX]
    if missing:
        tasks = [asyncio.ensure_future(_compute_and_store(s, session)) for s in missing]
        for task in tasks:
            task.add_done_callback(_log_failure)
        await asyncio.wait([asyncio.shield(t) for t in tasks], timeout=ON_DEMAND_SECONDS)
        with svc._session_local()() as db:
            rows.update(svc.latest_rows(db, missing, session, session))

    out: List[UnusualTodayRow] = []
    for sym in symbols:
        row = rows.get(sym)
        if row is not None:
            out.append(_row(row, body.detail))
        else:
            out.append(UnusualTodayRow(symbol=sym, status="not_checked",
                                       message=NOT_CHECKED if sym in known else NOT_COVERED))
    return UnusualTodayView(session_date=session, rows=out,
                            checked=sum(1 for r in out if r.status == "checked"),
                            unusual=sum(1 for r in out if r.unusual))
