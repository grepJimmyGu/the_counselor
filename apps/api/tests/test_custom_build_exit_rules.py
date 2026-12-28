"""Slice L5: `custom_build` exit rules ("in from an entry close until an exit
close"). Absent, nothing changes (tests/test_engine_golden.py holds every
strategy to main's output); present, these tests pin what it does.
"""
from __future__ import annotations

import asyncio

import pandas as pd
import pytest

from app.schemas.strategy import StrategyJSON
from app.services.backtester.engine import BacktestEngine, hold_until_exit
from tests.engine_golden_cases import fresh_db

T, F = True, False


def _series(values):
    return pd.Series(values, index=pd.date_range("2026-01-05", periods=len(values), freq="B"))


@pytest.mark.parametrize("entry, exit_, held", [
    # In on the entry close, held through closes with neither, out on the exit close.
    ([F, T, F, F, F, F], [F, F, F, F, T, F], [F, T, T, T, F, F]),
    # In: an entry close again changes nothing; out only on an exit close.
    ([T, T, T, F, F], [F, F, F, T, F], [T, T, T, F, F]),
    # Both true on a close while in: the exit wins and it goes out.
    ([T, F, T, F], [F, F, T, F], [T, T, F, F]),
    # Both true on a close while out: it stays out (entry needs the exit false).
    ([F, T, F, T], [F, T, F, F], [F, F, F, T]),
    # Out on the same close it would have gone in: nothing.
    ([T], [T], [F]),
    # A warm-up gap (NaN) is false on either side.
    ([None, T, F], [None, None, T], [F, T, F]),
])
def test_hold_until_exit(entry, exit_, held):
    got = hold_until_exit(_series(entry).astype(object), _series(exit_).astype(object))
    assert got.tolist() == held


def wilder_rsi(close: pd.Series, period: int) -> pd.Series:
    """RSI with Wilder's smoothing (an exponential average with alpha 1/period),
    written here from the definition rather than imported. (The engine's own
    `compute_rsi`, used by the "RSI low and high" rule type, averages plainly
    over the window: a different RSI.)"""
    change = close.diff()
    up = change.clip(lower=0).ewm(alpha=1 / period, adjust=False).mean()
    down = (-change.clip(upper=0)).ewm(alpha=1 / period, adjust=False).mean()
    return 100 - 100 / (1 + up / down.where(down != 0))


def pullback(symbol="BBB", rsi_below=5) -> dict:
    return {
        "strategy_name": "Pullback in an uptrend", "strategy_type": "custom_build", "universe": [symbol],
        "benchmark": "SPY", "start_date": "2017-06-01", "end_date": "2026-12-24", "initial_capital": 10000,
        "rebalance_frequency": "daily", "position_sizing": {"method": "equal_weight"},
        "rules": [
            {"primitive_id": "price_above_ma", "primitive_params": {"period": 200}, "operator": "is_true"},
            {"primitive_id": "rsi", "primitive_params": {"period": 2}, "operator": "lt", "threshold": rsi_below,
             "logic_with_prior": "AND"},
        ],
        "exit_rules": [
            {"primitive_id": "price_above_ma", "primitive_params": {"period": 5}, "operator": "is_true"},
        ],
    }


@pytest.fixture(scope="module")
def db():
    return fresh_db()


def _weights(db, body):
    engine = BacktestEngine()
    weights, close, _, _ = asyncio.run(engine.test_period_weights(db, StrategyJSON(**body)))
    return weights.iloc[:, 0], close.iloc[:, 0]


def test_the_pullback_rule_by_hand(db):
    """Every session of the test, worked out by hand from the closes: in on a
    close above the 200-day average with RSI(2) under 5, held until a close
    above the 5-day average (both averages simple, RSI Wilder's). The
    engine's holding is the same on every day."""
    held, _ = _weights(db, pullback())
    engine = BacktestEngine()
    # The closes the engine used, with the history before the start.
    universe, bench = asyncio.run(engine._load_prices(db, StrategyJSON(**pullback())))
    close = universe["BBB"]["adjusted_close"]
    above200 = close > close.rolling(200).mean()
    rsi2 = wilder_rsi(close, 2)
    above5 = close > close.rolling(5).mean()
    inside, by_hand = False, []
    for dt in close.index:
        if inside:
            if above5[dt]:
                inside = False
        elif above200[dt] and rsi2[dt] < 5 and not above5[dt]:
            inside = True
        by_hand.append(inside)
    by_hand = pd.Series(by_hand, index=close.index).reindex(held.index)
    assert (held > 0).tolist() == by_hand.tolist()
    assert 10 < int((held > 0).sum()) < len(held) // 2   # it trades, and is not always in


def test_exits_are_on_the_exit_rule_not_on_the_entry_turning_false(db):
    """Without exit rules the strategy is out the day RSI(2) rises; with them
    it stays in until a close above the 5-day average."""
    with_exit, _ = _weights(db, pullback())
    body = pullback()
    body.pop("exit_rules")
    entry_only, _ = _weights(db, body)
    assert int((with_exit > 0).sum()) > int((entry_only > 0).sum())
    # Every day the entry rule alone holds is also held with the exit rule.
    assert bool(((entry_only > 0) <= (with_exit > 0)).all())


def test_a_run_with_exit_rules_stores_nothing_and_counts_its_trades(db):
    from app.models.backtest import BacktestRecord

    result = asyncio.run(BacktestEngine().run(db, StrategyJSON(**pullback()), persist=False))
    assert result.summary is not None and result.summary.trades.finished > 0
    assert db.query(BacktestRecord).count() == 0


@pytest.mark.parametrize("change, message", [
    ({"strategy_type": "moving_average_filter", "rules": [{"lookback_days": 200}]}, "custom_build strategies only"),
    ({"exit_rules": []}, "at least one rule"),
    ({"exit_rules": [{"operator": "is_true"}]}, "missing primitive_id"),
    ({"exit_rules": [{"primitive_id": "rsi", "operator": "gt", "threshold": 70, "logic_with_prior": "AND"}]},
     "First exit rule"),
    ({"exit_rules": [{"primitive_id": "rsi", "operator": "gt", "threshold": 70},
                     {"primitive_id": "rsi", "operator": "gt", "threshold": 80}]}, "logic_with_prior set"),
])
def test_exit_rules_are_validated(change, message):
    body = {**pullback(), **change}
    with pytest.raises(ValueError, match=message):
        StrategyJSON(**body)


def test_a_saved_strategy_without_exit_rules_reads_as_before():
    body = pullback()
    body.pop("exit_rules")
    assert StrategyJSON(**body).exit_rules is None
    assert "exit_rules" not in StrategyJSON(**body).model_dump(exclude_none=True)
