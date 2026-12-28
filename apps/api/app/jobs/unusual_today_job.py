"""Slice L2: compute "unusual today" after the close.

Registered in main.py three times, New York time:
- Monday to Friday at 18:45, after the 18:30 paper-bot judgement.
- Monday to Friday at 21:45, for the rows the first run left incomplete (the
  provider's close bar is not always in by early evening; the paper bots
  run again at 21:30 for the same reason). A clean first run leaves it
  nothing to do.
- Tuesday to Saturday at 08:15, as the catch-up for the evening before.

Each run is for the last completed session (`last_completed_session`):
- On a closed day it names the session before. Its rows are already complete, so the run computes nothing.
- On an early close (1 pm) the run is still at 18:45, hours after the bar.

**Which symbols:** `services/unusual_today.symbols_to_check`. That is what the
server stores per user, plus twenty sample names; never the market.

**For each symbol:**
- The stored bars are topped up to the session (one provider call when behind).
- The filings route's answer and the signal-scan route's answer are computed and written as one row.
- A symbol whose row for the session is already complete is skipped. A second
  process running the same job (there is no leader lock) skips what the first
  finished, and the upsert never replaces a complete row.
- A failed symbol is counted and logged; the run goes on.

**Logging:** one WARNING line a run (production prints INFO for three loggers only).

**Trap #21:** APScheduler's BackgroundScheduler does not await coroutines,
so the entry point is a sync wrapper around `asyncio.run`. The SEC client's
limits are `PerLoop` and its in-flight guard a `SingleFlight` (trap #22).
"""
from __future__ import annotations

import asyncio
import logging
import time
from datetime import datetime
from typing import Dict, List, Optional

_log = logging.getLogger("livermore.unusual_today")

# (APScheduler id, days, hour, minute), New York time.
UNUSUAL_TODAY_SCHEDULE = (
    ("unusual_today_evening", "mon-fri", 18, 45),
    ("unusual_today_late", "mon-fri", 21, 45),
    ("unusual_today_catch_up", "tue-sat", 8, 15),
)
AT_ONCE = 3     # symbols computed at the same time


def check_unusual_today(now: Optional[datetime] = None) -> Dict[str, float]:
    """Public APScheduler entry point (sync; see the module doc)."""
    try:
        return asyncio.run(run(now))
    except Exception:
        _log.exception("unusual today run failed")
        return {"symbols": 0, "done": 0, "skipped": 0, "failed": 0, "rows": 0, "seconds": 0.0}


async def run(now: Optional[datetime] = None, symbols: Optional[List[str]] = None) -> Dict[str, float]:
    from app.services import unusual_today as svc
    from app.services.price_data_service import last_completed_session

    started = time.monotonic()
    session = last_completed_session(now)
    wanted = symbols if symbols is not None else svc.symbols_to_check(session)
    with svc._session_local()() as db:
        done_already = svc.complete_symbols(db, session)
    todo = [s for s in wanted if s not in done_already]
    totals = {"symbols": len(wanted), "done": 0, "skipped": len(wanted) - len(todo), "failed": 0,
              "rows": 0, "incomplete": 0, "topped_up": 0, "pruned": 0}
    per_symbol: List[float] = []

    async def one(symbol: str) -> None:
        t0 = time.monotonic()
        try:
            computed = await svc.compute(symbol, session, top_up=True)
            with svc._session_local()() as db:
                wrote = svc.write(db, computed, "nightly")
            totals["done"] += 1
            totals["rows"] += int(wrote)
            totals["incomplete"] += int(not computed.complete)
            totals["topped_up"] += int(computed.topped_up)
        except Exception as exc:  # a failed symbol never stops the run
            totals["failed"] += 1
            _log.warning("unusual today: %s failed (%s: %s)", symbol, type(exc).__name__, str(exc)[:200])
        per_symbol.append(time.monotonic() - t0)

    for chunk in svc.iter_chunks(todo, AT_ONCE):
        await asyncio.gather(*(one(s) for s in chunk))
    try:
        with svc._session_local()() as db:
            totals["pruned"] = svc.prune(db, session)
    except Exception:
        _log.exception("unusual today: prune failed")
    seconds = time.monotonic() - started
    totals["seconds"] = round(seconds, 1)
    totals["seconds_per_symbol"] = round(sum(per_symbol) / len(per_symbol), 2) if per_symbol else 0.0
    _log.warning(
        "unusual today for %s: %d symbols, %d done, %d already complete, %d failed, %d rows written, "
        "%d incomplete, %d topped up from the provider, %d old rows deleted, %.1f s (%.2f s a symbol)",
        session, totals["symbols"], totals["done"], totals["skipped"], totals["failed"], totals["rows"],
        totals["incomplete"], totals["topped_up"], totals["pruned"], seconds, totals["seconds_per_symbol"],
    )
    return totals
