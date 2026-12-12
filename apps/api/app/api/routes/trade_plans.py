"""Stored trades (revamp B1): considered on the trade screen, kept to be
watched or tracked.

Livermore places no order. "Watch" saves a trade watching; "I placed it"
records the entry the user made at their broker; the user closes it, with
how it ended. The monitor (B2) reminds from these rows and never changes a
trade's state.

Signed in only, and a user sees and changes only their own trades: another
user's id is a 404, never a 403, so ids cannot be probed.
"""
from __future__ import annotations

import uuid
from datetime import datetime
from typing import Dict, Iterable, List, Optional

from fastapi import APIRouter, Depends, HTTPException, Response
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from app.api.deps import get_current_user
from app.db.session import get_db
from app.models.notification_banner import NotificationBannerEntry
from app.models.trade_plan import TradePlan
from app.models.user import User
from app.services.notice_inbox import TRADE
from app.schemas.trade_plans import (
    FiredReminder,
    ReminderStatus,
    TradeClose,
    TradeEntered,
    TradePlanCreate,
    TradePlanUpdate,
    TradePlanView,
    TradeReminderNotice,
    TradeState,
    order_problem,
)

router = APIRouter(prefix="/api/trades", tags=["trades"])

# Trades not yet closed, per user: bounds the monitor's work. Closed ones do
# not count.
MAX_OPEN_TRADES_PER_USER = 50


# Reminders returned per trade, newest first. A trade has at most three
# reminder keys, and a moved price can fire again, so this is generous.
MAX_REMINDERS_PER_TRADE = 20


def _fired(row: TradePlan) -> Dict[str, FiredReminder]:
    out: Dict[str, FiredReminder] = {}
    for key, value in (row.fired or {}).items():
        if isinstance(value, dict) and value.get("at") and value.get("sent"):
            out[key] = FiredReminder(at=value["at"], sent=value["sent"])
    return out


def _reminders(db: Session, user_id: str, trade_ids: Iterable[str]) -> Dict[str, List[TradeReminderNotice]]:
    """The trade-reminder notices for these trades, in one query."""
    ids = list(trade_ids)
    out: Dict[str, List[TradeReminderNotice]] = {i: [] for i in ids}
    if not ids:
        return out
    rows = db.execute(
        select(NotificationBannerEntry)
        .where(
            NotificationBannerEntry.user_id == user_id,
            NotificationBannerEntry.source_kind == TRADE,
            NotificationBannerEntry.strategy_slug.in_(ids),
        )
        .order_by(NotificationBannerEntry.created_at.desc(), NotificationBannerEntry.id.desc())
    ).scalars().all()
    for r in rows:
        bucket = out.get(r.strategy_slug or "")
        if bucket is not None and len(bucket) < MAX_REMINDERS_PER_TRADE:
            bucket.append(TradeReminderNotice(
                id=r.id, title=r.title, body=r.body,
                created_at=r.created_at, read=r.acknowledged_at is not None,
            ))
    return out


def _one(db: Session, row: TradePlan) -> TradePlanView:
    return _view(row, _reminders(db, row.user_id, [row.id])[row.id])


def _view(row: TradePlan, reminders: Optional[List[TradeReminderNotice]] = None) -> TradePlanView:
    return TradePlanView(
        id=row.id, symbol=row.symbol, instrument=row.instrument,  # type: ignore[arg-type]
        entry=row.entry, give_up=row.give_up, target=row.target,
        risk_percent=row.risk_percent, quantity=row.quantity,
        horizon=row.horizon,  # type: ignore[arg-type]
        option=row.option, price_at_save=row.price_at_save,
        state=row.state,  # type: ignore[arg-type]
        entered_price=row.entered_price, entered_at=row.entered_at,
        origin=(row.origin or "considered"),  # type: ignore[arg-type]
        closed_at=row.closed_at, closed_reason=row.closed_reason,  # type: ignore[arg-type]
        closed_price=row.closed_price,
        fired=_fired(row), reminders=reminders or [],
        created_at=row.created_at, updated_at=row.updated_at,
    )


def _own(db: Session, user: User, trade_id: str) -> TradePlan:
    row = db.execute(
        select(TradePlan).where(TradePlan.id == trade_id, TradePlan.user_id == user.id)
    ).scalar_one_or_none()
    if row is None:
        raise HTTPException(status_code=404, detail="No such trade.")
    return row


def _conflict(detail: str) -> HTTPException:
    return HTTPException(status_code=409, detail=detail)


@router.post("", response_model=TradePlanView, status_code=201)
def create_trade(
    payload: TradePlanCreate,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> TradePlanView:
    open_count = db.execute(
        select(func.count()).select_from(TradePlan)
        .where(TradePlan.user_id == user.id, TradePlan.state != "closed")
    ).scalar_one()
    if open_count >= MAX_OPEN_TRADES_PER_USER:
        raise _conflict(
            f"You have {MAX_OPEN_TRADES_PER_USER} trades open or watched, the most there can be. "
            "Close one to add another."
        )
    now = datetime.utcnow()
    row = TradePlan(
        id=str(uuid.uuid4()), user_id=user.id, symbol=payload.symbol, instrument=payload.instrument,
        entry=payload.entry, give_up=payload.give_up, target=payload.target,
        risk_percent=payload.risk_percent, quantity=payload.quantity, horizon=payload.horizon,
        option=payload.option.model_dump(mode="json") if payload.option else None,
        price_at_save=payload.price_at_save, state=payload.state,
        entered_price=payload.entered_price, entered_at=now if payload.state == "in_trade" else None,
        origin=payload.origin,
        fired={}, created_at=now, updated_at=now,
    )
    db.add(row)
    db.commit()
    db.refresh(row)
    # A new trade has no reminders yet.
    return _view(row)


@router.get("", response_model=List[TradePlanView])
def list_trades(
    state: Optional[TradeState] = None,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> List[TradePlanView]:
    query = select(TradePlan).where(TradePlan.user_id == user.id)
    if state is not None:
        query = query.where(TradePlan.state == state)
    rows = db.execute(query.order_by(TradePlan.created_at.desc(), TradePlan.id)).scalars().all()
    reminders = _reminders(db, user.id, [row.id for row in rows])
    return [_view(row, reminders[row.id]) for row in rows]


def _clock(t) -> str:
    """9:30 → "9:30 am", 16:00 → "4:00 pm"."""
    hour = t.hour % 12 or 12
    return f"{hour}:{t.minute:02d} {'am' if t.hour < 12 else 'pm'}"


# Declared before "/{trade_id}", or "reminders" would be read as an id.
@router.get("/reminders", response_model=ReminderStatus)
def reminder_status(user: User = Depends(get_current_user)) -> ReminderStatus:
    """Whether the trade monitor is sending reminders. Reads one setting and
    the monitor's own hours and delay; writes nothing."""
    from app.core.config import get_settings
    from app.jobs import trade_monitor_job as monitor

    opens, closes = monitor.SESSION_OPEN, monitor.SESSION_CLOSE
    return ReminderStatus(
        sending=bool(get_settings().trade_monitor_enabled),
        hours=f"{_clock(opens)}–{_clock(closes)} ET, weekdays",
        opens=opens.strftime("%H:%M"), closes=closes.strftime("%H:%M"),
        time_zone=str(monitor.ET), delay_minutes=monitor.PRICE_DELAY_MINUTES,
        channels=["in the app", "by email"],
    )


@router.get("/{trade_id}", response_model=TradePlanView)
def get_trade(
    trade_id: str,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> TradePlanView:
    return _one(db, _own(db, user, trade_id))


@router.patch("/{trade_id}", response_model=TradePlanView)
def update_trade(
    trade_id: str,
    payload: TradePlanUpdate,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> TradePlanView:
    """Move a price. A moved price's reminder may fire again, for the new
    price: its entry in `fired` is cleared."""
    row = _own(db, user, trade_id)
    if row.state == "closed":
        raise _conflict("This trade is closed; its prices can't change.")
    holding = row.origin == "holding"
    if holding:
        # R67: a holding's prices are judged against the price now, which
        # becomes its `entry`; it has no entry of its own to move.
        if payload.entry is not None:
            raise HTTPException(status_code=422, detail="A holding has no entry to move.")
        if payload.price_now is None:
            raise HTTPException(status_code=422, detail="Send the price now to move a holding's prices.")
    elif payload.price_now is not None:
        raise HTTPException(status_code=422, detail="Only a holding takes the price now.")
    if payload.entry is not None and row.state != "watching":
        raise _conflict("The entry can't change once the trade is entered.")
    if holding:
        entry = payload.price_now
    else:
        entry = payload.entry if payload.entry is not None else row.entry
    give_up = payload.give_up if payload.give_up is not None else row.give_up
    target = payload.target if payload.target is not None else row.target
    problem = order_problem(row.instrument, entry, give_up, target)
    if problem:
        raise HTTPException(status_code=422, detail=problem)

    fired = dict(row.fired or {})
    for key, new, old in (("entry", payload.entry, row.entry), ("give_up", payload.give_up, row.give_up),
                          ("target", payload.target, row.target)):
        if new is not None and new != old:
            fired.pop(key, None)
    row.entry, row.give_up, row.target = entry, give_up, target
    # Reassigned, not changed in place, so the JSON column is always saved.
    row.fired = fired
    row.updated_at = datetime.utcnow()
    db.commit()
    db.refresh(row)
    return _one(db, row)


@router.post("/{trade_id}/entered", response_model=TradePlanView)
def record_entry(
    trade_id: str,
    payload: TradeEntered,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> TradePlanView:
    """"I placed it": the user entered the order at their broker."""
    row = _own(db, user, trade_id)
    if row.state != "watching":
        raise _conflict("Only a watched trade can be recorded as entered.")
    now = datetime.utcnow()
    row.state = "in_trade"
    row.entered_price = payload.price
    row.entered_at = now
    if payload.quantity is not None:
        row.quantity = payload.quantity
    row.updated_at = now
    db.commit()
    db.refresh(row)
    return _one(db, row)


@router.post("/{trade_id}/close", response_model=TradePlanView)
def close_trade(
    trade_id: str,
    payload: TradeClose,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> TradePlanView:
    """The user closes a trade and says how it ended. Closed is final."""
    row = _own(db, user, trade_id)
    if row.state == "closed":
        raise _conflict("This trade is already closed.")
    now = datetime.utcnow()
    row.state = "closed"
    row.closed_at = now
    row.closed_reason = payload.reason
    row.closed_price = payload.price
    row.updated_at = now
    db.commit()
    db.refresh(row)
    return _one(db, row)


@router.delete("/{trade_id}", status_code=204, response_class=Response)
def delete_trade(
    trade_id: str,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> Response:
    row = _own(db, user, trade_id)
    db.delete(row)
    db.commit()
    return Response(status_code=204)
