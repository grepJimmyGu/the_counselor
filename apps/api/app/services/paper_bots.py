"""Paper trading bots (Slice K3a): judge a rule once per session, keep its ledger.

WHAT A BOT DOES
  One of four rules on one US stock, with made-up money. After each
  session's close the rule is judged on that session's completed bar. If it
  says "hold" and the bot is in cash, the bot buys at that close with all its
  cash; if it says "out" and the bot holds shares, it sells them all at that
  close. No order is ever placed anywhere.

WHERE THE HOLDING COMES FROM
  `BacktestEngine.test_period_weights`, the same method `engine.run` builds
  every backtest on, with the bot's strategy (start = the bot's first judged
  session, end = the session being judged). The bot's holding on a session is
  therefore exactly `current_weights` of a backtest ending that session, and
  nothing is stored in `backtests`.

THE LEDGER IS ON RAW PRICES AND IS NEVER RESTATED
  Fills are at the session's raw close. A split on its date multiplies the
  shares held; a dividend on its ex-date adds shares × `dividend_amount` to
  cash. The backtest instead reinvests dividends through adjusted prices, so
  on a stock that pays dividends the two drift apart by the dividends' growth;
  with no dividends they agree to within the cost rounding stated below.

COSTS
  The engine's defaults: 5 bps commission + 5 bps slippage, 0.1% of the money
  moved, recorded on each fill. A buy pays 0.1% of the cash spent (exactly
  what the engine charges); a sale pays 0.1% of the proceeds, where the engine
  charges 0.1% of the value at the previous close. That difference is 0.1% of
  the day's move on a sale day: 0.002% of the account on a 2% day.

NEVER ON A STALE BAR, NEVER OUT OF ORDER
  A session is judged only when its own bar is stored. If it is not (after
  `ensure_last_close`), the bot waits and is caught up on a later run, session
  by session in order. A stock with no new bar for PAUSE_AFTER_SESSIONS
  sessions is paused with a reason.

IDEMPOTENT
  Each judged session is one `paper_bot_days` row, inserted with ON CONFLICT
  DO NOTHING on (bot_id, session_date) in the same transaction as its fill.
  A conflict means another process judged it; that run stops for the bot.
  State is always read back from the last stored day, never from memory.
"""
from __future__ import annotations

import logging
import re
import uuid
from dataclasses import dataclass
from datetime import date, datetime, timedelta
from typing import Any, Dict, List, Optional
from zoneinfo import ZoneInfo

import pandas as pd
from sqlalchemy import func, select, update
from sqlalchemy.orm import Session

from app.models.paper_bot import PaperBot, PaperBotDay, PaperBotFill
from app.models.price_bar import PriceBar
from app.models.symbol import SymbolCache
from app.schemas.strategy import StrategyJSON
from app.services.market_calendar import is_trading_day

_log = logging.getLogger("livermore.paper_bots")
_ET = ZoneInfo("America/New_York")

# ── The four rules (the K2 set), and the ranges accepted ────────────────────
# Ranges are provisional until the K2 pull request settles them; each is
# within what the engine runs.
RULES = ("moving_average_filter", "moving_average_crossover", "rsi_mean_reversion", "breakout")
PARAM_RANGES: Dict[str, Dict[str, tuple]] = {
    "moving_average_filter": {"window": (5, 400, 200)},
    "moving_average_crossover": {"fast_window": (5, 200, 50), "slow_window": (10, 400, 200)},
    "rsi_mean_reversion": {"window": (2, 50, 14), "buy_below": (5, 50, 30), "sell_above": (50, 95, 60)},
    "breakout": {"entry_window": (5, 250, 60), "exit_window": (5, 250, 20)},
}

DEFAULT_STARTING_CASH = 10_000.0
MIN_STARTING_CASH = 1_000.0
MAX_STARTING_CASH = 1_000_000.0
COST_BPS = 5.0          # commission, the engine's default
SLIPPAGE_BPS = 5.0      # slippage, the engine's default
COST_RATE = (COST_BPS + SLIPPAGE_BPS) / 10_000
PAUSE_AFTER_SESSIONS = 10

SALE_COST_NOTE = (
    "The bot pays 0.1% of the proceeds on a sale; the backtest charges 0.1% of the value at the "
    "previous close, so they differ by 0.1% of the day's move on each sale day (a few thousandths "
    "of a percent over a year)."
)
DIVIDEND_NOTE = (
    "The bot holds dividends as cash on their ex-date; the backtest reinvests them through "
    "adjusted prices, so on a stock that pays dividends the two differ by that much."
)

# A US stock or ETF symbol as the provider writes it: letters only, no
# exchange suffix (600519.SS), no class-share dot (BRK.B), no index caret.
_US_SYMBOL = re.compile(r"^[A-Z]{1,5}$")


class DeployRefused(ValueError):
    """The deploy request cannot become a bot; the message says why."""


# ── Building and describing a rule ──────────────────────────────────────────

def clean_params(rule: str, params: Optional[Dict[str, Any]]) -> Dict[str, int]:
    if rule not in RULES:
        raise DeployRefused(
            f"'{rule}' is not one of the rules a bot can run: " + ", ".join(RULES) + "."
        )
    params = dict(params or {})
    unknown = sorted(set(params) - set(PARAM_RANGES[rule]))
    if unknown:
        raise DeployRefused(f"Unknown settings for {rule}: {', '.join(unknown)}.")
    out: Dict[str, int] = {}
    for name, (low, high, default) in PARAM_RANGES[rule].items():
        value = params.get(name, default)
        try:
            number = int(value)
        except (TypeError, ValueError):
            raise DeployRefused(f"{name} must be a whole number.")
        if number != value and not (isinstance(value, float) and value.is_integer()):
            raise DeployRefused(f"{name} must be a whole number.")
        if not low <= number <= high:
            raise DeployRefused(f"{name} must be between {low} and {high}.")
        out[name] = number
    if rule == "moving_average_crossover" and out["fast_window"] >= out["slow_window"]:
        raise DeployRefused("The fast average must be shorter than the slow one.")
    if rule == "rsi_mean_reversion" and out["buy_below"] >= out["sell_above"]:
        raise DeployRefused("The RSI to buy below must be under the RSI to sell above.")
    return out


def build_strategy(symbol: str, rule: str, params: Dict[str, int], first_session: date,
                   starting_cash: float) -> StrategyJSON:
    """The StrategyJSON the engine runs for this bot. The stock is its own
    benchmark: the engine aligns prices to the benchmark's sessions, and a
    bot must not wait on another symbol's bar."""
    if rule == "moving_average_filter":
        rules = [{"indicator": "sma", "lookback_days": params["window"]}]
    elif rule == "moving_average_crossover":
        rules = [{"indicator": "sma", "fast_window": params["fast_window"], "slow_window": params["slow_window"]}]
    elif rule == "rsi_mean_reversion":
        rules = [
            {"indicator": "rsi", "lookback_days": params["window"], "threshold": params["buy_below"]},
            {"indicator": "rsi", "lookback_days": params["window"], "threshold": params["sell_above"]},
        ]
    else:
        rules = [{"indicator": "breakout", "entry_window": params["entry_window"],
                  "exit_window": params["exit_window"]}]
    return StrategyJSON(
        strategy_name=f"Paper bot: {symbol} {rule}",
        strategy_type=rule,
        universe=[symbol],
        benchmark=symbol,
        start_date=first_session,
        # Replaced by the session judged on every use; the schema wants an
        # end after the start.
        end_date=first_session + timedelta(days=1),
        initial_capital=starting_cash,
        rebalance_frequency="daily",
        transaction_cost_bps=COST_BPS,
        slippage_bps=SLIPPAGE_BPS,
        rules=rules,
        position_sizing={"method": "equal_weight"},
    )


def params_of(strategy: StrategyJSON) -> Dict[str, int]:
    rules = strategy.rules
    if strategy.strategy_type == "moving_average_filter":
        return {"window": rules[0].lookback_days}
    if strategy.strategy_type == "moving_average_crossover":
        return {"fast_window": rules[0].fast_window, "slow_window": rules[0].slow_window}
    if strategy.strategy_type == "rsi_mean_reversion":
        return {"window": rules[0].lookback_days, "buy_below": int(rules[0].threshold),
                "sell_above": int(rules[1].threshold)}
    return {"entry_window": rules[0].entry_window, "exit_window": rules[0].exit_window}


def rule_in_words(strategy: StrategyJSON) -> str:
    s, p = strategy.universe[0], params_of(strategy)
    t = strategy.strategy_type
    if t == "moving_average_filter":
        return f"Hold {s} while its close is above its {p['window']}-day average; otherwise hold cash."
    if t == "moving_average_crossover":
        return (f"Hold {s} while its {p['fast_window']}-day average is above its "
                f"{p['slow_window']}-day average; otherwise hold cash.")
    if t == "rsi_mean_reversion":
        return (f"Buy {s} when its {p['window']}-day RSI closes below {p['buy_below']}; "
                f"sell when it closes above {p['sell_above']}.")
    return (f"Buy {s} when it closes above its highest high of the previous {p['entry_window']} sessions; "
            f"sell when it closes below its lowest close of the previous {p['exit_window']}.")


def check_symbol(db: Session, symbol: str) -> str:
    """A US stock or ETF, or DeployRefused. The market calendar's
    `is_us_listed` is the price store's closed-day test, from the name alone,
    and leans towards US when unsure; it is not relied on here."""
    sym = (symbol or "").strip().upper()
    if not _US_SYMBOL.match(sym):
        raise DeployRefused(
            f"{sym or 'That'} is not a US stock or ETF symbol. Bots run on US stocks and ETFs only."
        )
    known = db.get(SymbolCache, sym)
    if known is not None:
        region = (known.region or "").lower()
        if (known.country and known.country.upper() not in ("US", "USA")) or \
                (known.currency and known.currency.upper() != "USD") or \
                (region and "united states" not in region):
            raise DeployRefused(f"{sym} is not listed in the US. Bots run on US stocks and ETFs only.")
        if (known.instrument_type or "").lower() in ("cryptocurrency", "crypto", "currency", "index"):
            raise DeployRefused(f"{sym} is not a stock or ETF. Bots run on US stocks and ETFs only.")
    return sym


def first_session_for(now: Optional[datetime] = None) -> date:
    """The first session whose close the bot judges: today's when deployed on
    a trading day before its 4 pm New York close, otherwise the next one."""
    at = (now or datetime.now(_ET)).astimezone(_ET)
    day = at.date()
    if at.hour >= 16 or not is_trading_day(day):
        day += timedelta(days=1)
        while not is_trading_day(day):
            day += timedelta(days=1)
    return day


def sessions_after(day: date, through: date) -> List[date]:
    """Trading days strictly after `day`, up to and including `through`."""
    out, d = [], day + timedelta(days=1)
    while d <= through:
        if is_trading_day(d):
            out.append(d)
        d += timedelta(days=1)
    return out


def sessions_from(day: date, through: date) -> List[date]:
    return sessions_after(day - timedelta(days=1), through)


# ── Judging ─────────────────────────────────────────────────────────────────

@dataclass
class _State:
    shares: float
    cash: float
    held_shares: Optional[float]
    held_cash: float
    last_session: Optional[date]


def _state(db: Session, bot: PaperBot) -> _State:
    row = db.execute(
        select(PaperBotDay).where(PaperBotDay.bot_id == bot.id)
        .order_by(PaperBotDay.session_date.desc()).limit(1)
    ).scalar_one_or_none()
    if row is None:
        return _State(0.0, bot.starting_cash, None, 0.0, None)
    return _State(row.shares, row.cash, row.held_shares, row.held_cash, row.session_date)


def _bars(db: Session, symbol: str, start: date, end: date) -> Dict[date, PriceBar]:
    rows = db.execute(
        select(PriceBar).where(PriceBar.symbol == symbol, PriceBar.trading_date >= start,
                               PriceBar.trading_date <= end)
    ).scalars().all()
    return {r.trading_date: r for r in rows}


def latest_bar_date(db: Session, symbol: str) -> Optional[date]:
    return db.execute(select(func.max(PriceBar.trading_date)).where(PriceBar.symbol == symbol)).scalar()


def _insert_ignore(db: Session, model, values: dict) -> bool:
    """INSERT ... ON CONFLICT DO NOTHING; True when the row was added."""
    if db.get_bind().dialect.name == "postgresql":
        from sqlalchemy.dialects.postgresql import insert
    else:
        from sqlalchemy.dialects.sqlite import insert
    result = db.execute(insert(model).values(**values).on_conflict_do_nothing(
        index_elements=["bot_id", "session_date"]))
    return bool(result.rowcount)


def _apply_actions(shares: float, cash: float, bar: PriceBar) -> tuple:
    """A split on its date, then a dividend on its ex-date (per share as of that
    date, so after a same-day split)."""
    split = bar.split_coefficient or 1.0
    if split and split != 1.0:
        shares *= split
    dividend = bar.dividend_amount or 0.0
    if dividend:
        cash += shares * dividend
    return shares, cash


def _judge_session(db: Session, bot: PaperBot, session: date, bar: PriceBar, hold: bool,
                   prev_open_for: Optional[date]) -> bool:
    """Write one session's day (and fill). False when another process already
    wrote it (the transaction is rolled back)."""
    state = _state(db, bot)
    shares, cash = state.shares, state.cash
    held_shares, held_cash = state.held_shares, state.held_cash
    if state.last_session is not None:
        shares, cash = _apply_actions(shares, cash, bar)
        if held_shares is not None:
            held_shares, held_cash = _apply_actions(held_shares, held_cash, bar)
    close = float(bar.close)
    if held_shares is None:     # the first judged close: the comparison buys and holds
        held_shares, held_cash = bot.starting_cash / close, 0.0

    fill: Optional[dict] = None
    if hold and shares == 0 and cash > 0:
        cost = cash * COST_RATE
        bought = (cash - cost) / close
        shares, cash = bought, 0.0
        fill = {"side": "buy", "shares": bought, "cost": cost}
    elif not hold and shares > 0:
        proceeds = shares * close
        cost = proceeds * COST_RATE
        fill = {"side": "sell", "shares": shares, "cost": cost}
        shares, cash = 0.0, cash + proceeds - cost

    added = _insert_ignore(db, PaperBotDay, {
        "bot_id": bot.id, "session_date": session, "desired": "in" if hold else "out",
        "shares": shares, "cash": cash, "close": close, "value": cash + shares * close,
        "held_shares": held_shares, "held_cash": held_cash,
        "held_value": held_cash + held_shares * close, "created_at": datetime.utcnow(),
    })
    if not added:
        db.rollback()
        return False
    if fill is not None:
        _insert_ignore(db, PaperBotFill, {
            "bot_id": bot.id, "session_date": session, "side": fill["side"], "shares": fill["shares"],
            "price": close, "cost": fill["cost"], "cash_after": cash, "shares_after": shares,
            "next_open": None, "created_at": datetime.utcnow(),
        })
    if prev_open_for is not None and bar.open:
        db.execute(update(PaperBotFill).where(
            PaperBotFill.bot_id == bot.id, PaperBotFill.session_date == prev_open_for,
            PaperBotFill.next_open.is_(None),
        ).values(next_open=float(bar.open)))
    db.execute(update(PaperBot).where(PaperBot.id == bot.id).values(last_judged_session=session))
    db.commit()
    return True


async def holdings(engine, db: Session, bot: PaperBot, through: date) -> pd.Series:
    """True on each session the rule says hold, from the first session to
    `through`: the engine's own weights (see module doc)."""
    strategy = StrategyJSON.model_validate(bot.rule).model_copy(
        update={"start_date": bot.first_session, "end_date": through})
    weights, _, _, _ = await engine.test_period_weights(db, strategy)
    column = weights[bot.symbol] if bot.symbol in weights.columns else weights.iloc[:, 0]
    return pd.Series((column > 0).to_numpy(), index=[ts.date() for ts in column.index])


async def judge_bot(engine, db: Session, bot: PaperBot, target: date) -> Dict[str, Any]:
    """Judge every session the bot is owed up to `target`, in order, stopping
    at the first one whose bar is not stored. Returns what happened."""
    bot_id, symbol = bot.id, bot.symbol
    state = _state(db, bot)
    start = bot.first_session if state.last_session is None else state.last_session + timedelta(days=1)
    pending = sessions_from(start, target)
    if not pending:
        return {"bot": bot_id, "judged": 0, "waiting": False}

    latest = latest_bar_date(db, symbol)
    behind = sessions_after(latest, target) if latest is not None else pending
    if len(behind) >= PAUSE_AFTER_SESSIONS:
        reason = (f"No prices for {symbol} since {latest.isoformat() if latest else 'the start'}; "
                  f"the bot judges nothing until they return.")
        db.execute(update(PaperBot).where(PaperBot.id == bot_id, PaperBot.status == "running")
                   .values(status="paused", reason=reason))
        db.commit()
        _log.warning("paper bot %s paused: %s has no bars for %d sessions", bot_id, symbol, len(behind))
        return {"bot": bot_id, "judged": 0, "waiting": True, "paused": True}

    bars = _bars(db, symbol, pending[0], pending[-1])
    ready: List[date] = []
    for session in pending:
        if session not in bars:
            break                   # never judged on a stale bar, never out of order
        ready.append(session)
    if not ready:
        return {"bot": bot_id, "judged": 0, "waiting": True}

    hold = await holdings(engine, db, bot, ready[-1])
    judged = 0
    previous = state.last_session
    for session in ready:
        if session not in hold.index:
            _log.warning("paper bot %s: no engine holding for %s on %s; waiting", bot_id, symbol, session)
            break
        if not _judge_session(db, bot, session, bars[session], bool(hold.loc[session]), previous):
            break                   # another process judged it; it carries on from there
        judged += 1
        previous = session
    return {"bot": bot_id, "judged": judged, "waiting": len(ready) < len(pending) or judged < len(ready)}


async def judge_all(engine, market_data, db: Session, target: date) -> Dict[str, int]:
    """One run of the job: every running bot, up to the session `target`."""
    bots = db.execute(select(PaperBot).where(PaperBot.status == "running")).scalars().all()
    ids = [(b.id, b.symbol) for b in bots]
    topped_up: set = set()
    totals = {"bots": len(ids), "judged": 0, "waiting": 0, "errors": 0}
    for bot_id, symbol in ids:
        try:
            if symbol not in topped_up:
                latest = latest_bar_date(db, symbol)
                if latest is None or latest < target:
                    await market_data.ensure_last_close(db, symbol)   # never raises
                topped_up.add(symbol)
            bot = db.get(PaperBot, bot_id)
            if bot is None or bot.status != "running":
                continue
            result = await judge_bot(engine, db, bot, target)
            totals["judged"] += result["judged"]
            totals["waiting"] += int(bool(result.get("waiting")))
        except Exception:
            db.rollback()
            totals["errors"] += 1
            _log.exception("paper bot %s (%s) could not be judged", bot_id, symbol)
    return totals


def new_bot(user_id: str, symbol: str, strategy: StrategyJSON, starting_cash: float,
            first_session: date) -> PaperBot:
    return PaperBot(
        id=str(uuid.uuid4()), user_id=user_id, symbol=symbol,
        rule=strategy.model_dump(mode="json"), starting_cash=starting_cash, status="running",
        created_at=datetime.utcnow(), first_session=first_session,
    )
