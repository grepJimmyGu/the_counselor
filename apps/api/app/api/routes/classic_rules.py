"""Slice L5: `POST /api/classic-rules`, every published rule on one stock.

POST because it may compute and store. Signed in: the table for the last
completed session is returned from storage, or computed now (about a second)
and kept until the next close. Signed out: the stored table only, otherwise
`not_run`; nobody outside can make the server compute. Not used by the phone
yet (the planner checks it against production first).

All rows come back in the fixed order of `data/classic_rules.CLASSIC_RULES`,
losers included, with a count line. There is no ranking and no "best". No
database connection is held while it computes (trap 13).
"""
from __future__ import annotations

import asyncio
from datetime import datetime, timezone

from fastapi import APIRouter, Depends
from sqlalchemy.orm import Session

from app.api.deps import _LEGACY_USER_ID, get_current_user_or_anonymous
from app.data.russell3000_sectors import RUSSELL3000_SECTORS
from app.data.sp500_tickers import SP500_TICKERS
from app.db.session import get_db
from app.models.user import User
from app.schemas.classic_rules import ClassicRulesRequest, ClassicRulesView
from app.services import classic_rules as svc
from app.services.unusual_today import us_symbol

router = APIRouter(prefix="/api/classic-rules", tags=["classic-rules"])


def _now() -> datetime:
    return datetime.now(timezone.utc)


@router.post("", response_model=ClassicRulesView)
async def classic_rules(
    body: ClassicRulesRequest,
    user: User = Depends(get_current_user_or_anonymous),
    db: Session = Depends(get_db),
) -> ClassicRulesView:
    from app.services.price_data_service import last_completed_session

    signed_in = user.id != _LEGACY_USER_ID   # a plain value before the session closes
    db.close()
    session = last_completed_session(_now())
    symbol = us_symbol(body.symbol)
    if symbol is None or symbol not in (set(SP500_TICKERS) | set(RUSSELL3000_SECTORS)):
        return ClassicRulesView(symbol=(symbol or body.symbol.strip().upper())[:16], session_date=session,
                                status="not_covered", message="Livermore doesn't run the rules on this stock.")
    kept = svc.stored(symbol, session)
    if kept is not None:
        return kept
    if not signed_in:
        return ClassicRulesView(symbol=symbol, session_date=session, status="not_run",
                                message=f"Sign in to run the rules on {symbol}.")
    view = await asyncio.to_thread(svc.compute_sync, symbol, session)
    if view.status == "ready":
        svc.store(view)
    return view
