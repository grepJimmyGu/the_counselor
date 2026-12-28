"""Paper trading bots (K3a): judge every running bot after the close.

Registered in main.py three times, New York time: Monday to Friday at 18:30
and 21:30, and Tuesday to Saturday at 08:00 as the catch-up for the evening
before. Each run judges up to the last completed session
(`last_completed_session`), so a weekend or a holiday adds no session and
judges nothing, and a run that finds a bar missing leaves that session for
the next run.

The scheduler starts in every process with no leader lock, so two runs can
overlap (they do during a deploy). Each judged session is one row under a
unique (bot, session) key, written insert-or-do-nothing: the second writer
finds it done and moves on (see app/services/paper_bots.py).

**Trap #21** (apps/api/CLAUDE.md): APScheduler's BackgroundScheduler does
not await coroutines, so the public entry point is a sync wrapper around
`asyncio.run`. The engine and the price service hold no asyncio primitives
shared across loops (trap #22): the top-up's in-flight guard is a
`SingleFlight`, which keeps one per event loop.
"""
from __future__ import annotations

import asyncio
import logging
from datetime import datetime
from typing import Dict, Optional

from app.db.session import SessionLocal

_log = logging.getLogger("livermore.paper_bots")

# (APScheduler id, days, hour, minute), New York time. main.py registers these
# only while `paper_bots_enabled` is on.
PAPER_BOT_SCHEDULE = (
    ("paper_bots_evening", "mon-fri", 18, 30),
    ("paper_bots_late", "mon-fri", 21, 30),
    ("paper_bots_catch_up", "tue-sat", 8, 0),
)


def judge_paper_bots(now: Optional[datetime] = None) -> Dict[str, int]:
    """Public APScheduler entry point (sync; see the module doc). Returns at
    once, judging nothing, while `paper_bots_enabled` is off."""
    from app.core.config import get_settings

    if not get_settings().paper_bots_enabled:
        return {"bots": 0, "judged": 0, "waiting": 0, "errors": 0, "switched_off": 1}
    try:
        return asyncio.run(_judge_paper_bots_async(now))
    except Exception:
        _log.exception("paper bot run failed")
        return {"bots": 0, "judged": 0, "waiting": 0, "errors": 1}


async def _judge_paper_bots_async(now: Optional[datetime] = None) -> Dict[str, int]:
    from app.services.backtester.engine import BacktestEngine
    from app.services.paper_bots import judge_all
    from app.services.price_data_service import last_completed_session

    engine = BacktestEngine()
    target = last_completed_session(now)
    db = SessionLocal()
    try:
        totals = await judge_all(engine, engine.market_data, db, target)
    finally:
        db.close()
    if totals["bots"]:
        # Production prints INFO only for three loggers: a run must be visible.
        _log.warning(
            "paper bots judged through %s: %d bots, %d sessions judged, %d waiting on a bar, %d errors",
            target, totals["bots"], totals["judged"], totals["waiting"], totals["errors"],
        )
    return totals
