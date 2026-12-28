"""Paper trading bots (K3a): deploy a rule on one US stock with made-up money.

Signed in only, and a user sees and changes only their own bots: another
user's id is a 404, never a 403, so ids cannot be probed. Nothing here, and
nothing in the job that judges the bots, places an order anywhere or writes
to `position_states` or `backtests`.
"""
from __future__ import annotations

from datetime import datetime
from typing import Dict, List, Optional

from fastapi import APIRouter, Depends, HTTPException, Response
from sqlalchemy import delete, func, select
from sqlalchemy.orm import Session

from app.api.deps import get_current_user
from app.api.entitlement_errors import upgrade_error
from app.db.session import get_db
from app.models.paper_bot import PaperBot, PaperBotDay, PaperBotFill
from app.models.user import User
from app.schemas.paper_bots import (
    BacktestComparison,
    PaperBotCreate,
    PaperBotDayView,
    PaperBotDetail,
    PaperBotFillView,
    PaperBotList,
    PaperBotSummary,
)
from app.schemas.strategy import StrategyJSON
from app.services import paper_bots as svc
from app.services.entitlements import PAPER_BOTS_MAX_RUNNING
from app.services.price_data_service import last_completed_session

router = APIRouter(prefix="/api/paper-bots", tags=["paper-bots"])

FILL_BASIS = (
    "Each trade fills at the raw close of the session the rule was judged on, after that close, "
    "as the backtest does; costs are 0.05% commission and 0.05% slippage on the money moved. "
    "A split multiplies the shares held on its date. " + svc.DIVIDEND_NOTE + " "
    "The next session's open is shown beside each fill for what an order placed after the close "
    "would have got; the account uses the close."
)


def _day(day) -> str:
    """The app's date style in a sentence: "Nov 2, 2026"."""
    return f"{day.strftime('%b')} {day.day}, {day.year}"


def _engine():
    from app.services.backtester.engine import BacktestEngine
    return BacktestEngine()


def _own(db: Session, user_id: str, bot_id: str) -> PaperBot:
    bot = db.get(PaperBot, bot_id)
    if bot is None or bot.user_id != user_id:
        raise HTTPException(status_code=404, detail="No such bot.")
    return bot


def _last_days(db: Session, bot_ids: List[str]) -> Dict[str, PaperBotDay]:
    if not bot_ids:
        return {}
    latest = (
        select(PaperBotDay.bot_id, func.max(PaperBotDay.session_date).label("d"))
        .where(PaperBotDay.bot_id.in_(bot_ids)).group_by(PaperBotDay.bot_id).subquery()
    )
    rows = db.execute(
        select(PaperBotDay).join(latest, (PaperBotDay.bot_id == latest.c.bot_id)
                                 & (PaperBotDay.session_date == latest.c.d))
    ).scalars().all()
    return {r.bot_id: r for r in rows}


def _unseen(db: Session, bots: List[PaperBot]) -> Dict[str, int]:
    out: Dict[str, int] = {}
    for bot in bots:
        query = select(func.count()).select_from(PaperBotFill).where(PaperBotFill.bot_id == bot.id)
        if bot.fills_seen_at is not None:
            query = query.where(PaperBotFill.created_at > bot.fills_seen_at)
        out[bot.id] = int(db.execute(query).scalar() or 0)
    return out


def _waiting_on(bot: PaperBot) -> Optional[str]:
    """The session a running bot is owed and has not been judged on: the
    first one after its last judged close (or its first session), when that
    session's close has passed. Computed with the market calendar."""
    if bot.status != "running":
        return None
    expected = last_completed_session()
    start = bot.first_session if bot.last_judged_session is None else bot.last_judged_session
    owed = (svc.sessions_from(start, expected) if bot.last_judged_session is None
            else svc.sessions_after(start, expected))
    return owed[0].isoformat() if owed else None


def _summary(bot: PaperBot, last: Optional[PaperBotDay], unseen: int) -> dict:
    strategy = StrategyJSON.model_validate(bot.rule)
    value = last.value if last is not None else bot.starting_cash
    return dict(
        id=bot.id, symbol=bot.symbol, rule=strategy.strategy_type, params=svc.params_of(strategy),
        rule_in_words=svc.rule_in_words(strategy), status=bot.status, reason=bot.reason,
        starting_cash=bot.starting_cash, first_session=bot.first_session.isoformat(),
        last_judged_session=bot.last_judged_session.isoformat() if bot.last_judged_session else None,
        value=value, change=value / bot.starting_cash - 1,
        holding="in" if last is not None and last.shares > 0 else "out",
        unseen_fills=unseen, created_at=bot.created_at.isoformat(),
        held_value=last.held_value if last is not None else None,
        held_change=(last.held_value / bot.starting_cash - 1) if last is not None else None,
        waiting_on=_waiting_on(bot),
    )


@router.post("", response_model=PaperBotSummary, status_code=201)
async def deploy_bot(
    payload: PaperBotCreate,
    user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> PaperBotSummary:
    from app.core.config import get_settings

    if not get_settings().paper_bots_enabled:
        raise HTTPException(status_code=503, detail="Paper bots are switched off.")
    user_id = user.id
    tier = user.plan.tier if user.plan is not None else "scout"
    try:
        symbol = svc.check_symbol(db, payload.symbol)
        params = svc.clean_params(payload.rule, payload.params)
    except svc.DeployRefused as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc

    running = db.execute(
        select(func.count()).select_from(PaperBot)
        .where(PaperBot.user_id == user_id, PaperBot.status == "running")
    ).scalar() or 0
    if running >= PAPER_BOTS_MAX_RUNNING:
        exc = upgrade_error(
            "paper_bots_limit_reached", current_tier=tier,
            current_value=str(running), limit_value=str(PAPER_BOTS_MAX_RUNNING),
        )
        exc.detail["entitlement"]["detail"] = (
            f"You have {running} running bots, the most allowed. Stop one to deploy another."
        )
        raise exc

    first = svc.first_session_for()
    strategy = svc.build_strategy(symbol, payload.rule, params, first, payload.starting_cash)
    engine = _engine()
    # The rule needs its warm-up history stored before its first session.
    try:
        await engine.market_data.get_price_frame(
            db, symbol, last_completed_session(), last_completed_session(),
            lookback_days=engine._compute_lookback(strategy),
        )
    except Exception:  # noqa: BLE001 — the check below says what is missing
        pass
    if svc.latest_bar_date(db, symbol) is None:
        raise HTTPException(status_code=400, detail=f"Livermore has no price history for {symbol}.")

    bot = svc.new_bot(user_id, symbol, strategy, payload.starting_cash, first)
    db.add(bot)
    db.commit()
    db.refresh(bot)
    return PaperBotSummary(**_summary(bot, None, 0))


@router.get("", response_model=PaperBotList)
def list_bots(user: User = Depends(get_current_user), db: Session = Depends(get_db)) -> PaperBotList:
    bots = db.execute(
        select(PaperBot).where(PaperBot.user_id == user.id).order_by(PaperBot.created_at.desc())
    ).scalars().all()
    last = _last_days(db, [b.id for b in bots])
    unseen = _unseen(db, bots)
    return PaperBotList(
        bots=[PaperBotSummary(**_summary(b, last.get(b.id), unseen[b.id])) for b in bots],
        unseen_fills=sum(unseen.values()),
        running=sum(1 for b in bots if b.status == "running"),
        max_running=PAPER_BOTS_MAX_RUNNING,
    )


@router.get("/{bot_id}", response_model=PaperBotDetail)
async def bot_detail(bot_id: str, user: User = Depends(get_current_user),
                     db: Session = Depends(get_db)) -> PaperBotDetail:
    bot = _own(db, user.id, bot_id)
    days = db.execute(
        select(PaperBotDay).where(PaperBotDay.bot_id == bot.id).order_by(PaperBotDay.session_date)
    ).scalars().all()
    fills = db.execute(
        select(PaperBotFill).where(PaperBotFill.bot_id == bot.id).order_by(PaperBotFill.session_date)
    ).scalars().all()
    seen_at = bot.fills_seen_at
    unseen = sum(1 for f in fills if seen_at is None or f.created_at > seen_at)
    summary = _summary(bot, days[-1] if days else None, unseen)

    comparison: Optional[BacktestComparison] = None
    unavailable: Optional[str] = None
    if len(days) >= 2:
        strategy = StrategyJSON.model_validate(bot.rule).model_copy(update={
            "start_date": days[0].session_date, "end_date": days[-1].session_date,
            "initial_capital": bot.starting_cash,
        })
        try:
            result = await _engine().run(db, strategy, persist=False)
            comparison = BacktestComparison(
                start=days[0].session_date.isoformat(), end=days[-1].session_date.isoformat(),
                backtest_value=result.equity_curve[-1].value, bot_value=days[-1].value,
                note=(f"The backtest of this rule from {_day(days[0].session_date)} to "
                      f"{_day(days[-1].session_date)} ends at ${result.equity_curve[-1].value:,.2f}; "
                      f"the bot is at ${days[-1].value:,.2f}. " + svc.SALE_COST_NOTE + " "
                      + svc.DIVIDEND_NOTE),
            )
        except Exception:  # noqa: BLE001 — the ledger is still shown
            svc._log.exception("paper bot %s: comparison backtest failed", bot.id)
            unavailable = "The backtest for comparison could not be run just now."
    else:
        unavailable = ("No session has been judged yet." if not days
                       else "A backtest needs two judged sessions; this bot has one.")

    return PaperBotDetail(
        **summary,
        days=[PaperBotDayView(
            session_date=d.session_date.isoformat(), desired=d.desired, close=d.close, shares=d.shares,
            cash=d.cash, value=d.value, held_value=d.held_value) for d in days],
        fills=[PaperBotFillView(
            session_date=f.session_date.isoformat(), side=f.side, shares=f.shares, price=f.price,
            cost=f.cost, cash_after=f.cash_after, shares_after=f.shares_after, next_open=f.next_open,
            seen=seen_at is not None and f.created_at <= seen_at) for f in fills],
        costs_paid=sum(f.cost for f in fills),
        fill_basis=FILL_BASIS,
        comparison=comparison,
        comparison_unavailable=unavailable,
    )


@router.post("/{bot_id}/seen", status_code=204, response_class=Response)
def mark_seen(bot_id: str, user: User = Depends(get_current_user), db: Session = Depends(get_db)) -> Response:
    bot = _own(db, user.id, bot_id)
    bot.fills_seen_at = datetime.utcnow()
    db.commit()
    return Response(status_code=204)


@router.post("/{bot_id}/stop", response_model=PaperBotSummary)
def stop_bot(bot_id: str, user: User = Depends(get_current_user), db: Session = Depends(get_db)) -> PaperBotSummary:
    bot = _own(db, user.id, bot_id)
    if bot.status != "stopped":
        bot.status = "stopped"
        bot.stopped_at = datetime.utcnow()
        db.commit()
        db.refresh(bot)
    last = _last_days(db, [bot.id]).get(bot.id)
    return PaperBotSummary(**_summary(bot, last, _unseen(db, [bot])[bot.id]))


@router.delete("/{bot_id}", status_code=204, response_class=Response)
def delete_bot(bot_id: str, user: User = Depends(get_current_user), db: Session = Depends(get_db)) -> Response:
    bot = _own(db, user.id, bot_id)
    db.execute(delete(PaperBotFill).where(PaperBotFill.bot_id == bot.id))
    db.execute(delete(PaperBotDay).where(PaperBotDay.bot_id == bot.id))
    db.delete(bot)
    db.commit()
    return Response(status_code=204)
