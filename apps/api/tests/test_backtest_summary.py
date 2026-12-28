"""The plain summary of a one-stock test (Slice K2, "Test a rule").

Hand-built results pin the arithmetic and every degenerate case; one engine
run on fixed prices checks the summary is attached and agrees with the
result it summarises.
"""
from __future__ import annotations

import math
from datetime import date, timedelta
from typing import List, Optional
from unittest.mock import MagicMock

import pytest

from app.schemas.backtest import BacktestMetrics, BacktestResult, CurvePoint, TradeLogItem
from app.schemas.strategy import StrategyJSON
from app.services.backtester.summary import HELD_COSTS_NOTE, build_summary

D0 = date(2016, 1, 4)


def _strategy(universe=("NVDA",)) -> StrategyJSON:
    return StrategyJSON.model_validate({
        "strategy_name": "Test a rule", "strategy_type": "moving_average_filter",
        "universe": list(universe), "benchmark": "SPY",
        "start_date": "2016-01-04", "end_date": "2026-12-24", "initial_capital": 10_000,
        "rebalance_frequency": "daily", "rules": [{"lookback_days": 200}],
        "position_sizing": {"method": "equal_weight"},
    })


def _metrics(time_in_market: float = 0.6, rule_rate: float = 0.4321,
             held_rate: Optional[float] = None) -> BacktestMetrics:
    zero = {name: 0.0 for name, field in BacktestMetrics.model_fields.items() if field.is_required()}
    zero["number_of_trades"] = 0
    zero["time_in_market"] = time_in_market
    zero["annualized_return"] = rule_rate
    return BacktestMetrics(**zero, buy_and_hold_annualized_return=held_rate)


def _curve(values: List[float], start: date = D0, step: int = 1) -> List[CurvePoint]:
    return [CurvePoint(date=start + timedelta(days=i * step), value=v) for i, v in enumerate(values)]


def _trade(entry: date, exit_: date, r: float) -> TradeLogItem:
    return TradeLogItem(symbol="NVDA", entry_date=entry, exit_date=exit_, entry_price=1.0,
                        exit_price=1.0 + r, return_pct=r, holding_period_days=(exit_ - entry).days)


def _result(equity, held, trades, weights: Optional[float] = 0.0, universe=("NVDA",)) -> BacktestResult:
    return BacktestResult(
        backtest_id="t", strategy_json=_strategy(universe), metrics=_metrics(),
        equity_curve=equity, benchmark_curve=[], buy_and_hold_curve=held, drawdown_curve=[],
        trade_log=trades, annual_returns=[], monthly_returns=[], warnings=[],
        current_weights=None if weights is None else {u: weights for u in universe},
    )


# A rule that rose to 30,000, fell to 15,000 (a 50% fall), and ended at 60,000;
# held ended at 40,000 after falling 75% from 80,000.
EQUITY = _curve([10_000, 20_000, 30_000, 15_000, 45_000, 60_000], step=365)
HELD = _curve([10_000, 40_000, 80_000, 20_000, 30_000, 40_000], step=365)
TRADES = [
    _trade(D0, D0 + timedelta(days=700), 2.0),             # +200%
    _trade(D0 + timedelta(days=800), D0 + timedelta(days=900), -0.5),
    _trade(D0 + timedelta(days=1000), D0 + timedelta(days=1700), 1.5),   # +150%
]


def test_both_lines_their_ending_values_rates_and_largest_falls():
    s = build_summary(_result(EQUITY, HELD, TRADES))
    assert s.symbol == "NVDA" and s.starting_value == 10_000
    assert s.first_date == D0 and s.last_date == D0 + timedelta(days=5 * 365)
    assert s.rule.ending_value == 60_000 and s.held.ending_value == 40_000
    # The rule's rate is the engine's own (the stored metrics); the held
    # rate falls back to the summary's formula where the engine has none.
    assert s.rule.yearly_rate == 0.4321 and s.rule.yearly_rate_source == "engine"
    years = (5 * 365) / 365.25
    assert s.held.yearly_rate == pytest.approx(4 ** (1 / years) - 1) and s.held.yearly_rate_source == "summary"
    assert s.rule.largest_fall == pytest.approx(-0.5)
    assert s.rule.largest_fall_peak_date == D0 + timedelta(days=2 * 365)
    assert s.rule.largest_fall_trough_date == D0 + timedelta(days=3 * 365)
    assert s.held.largest_fall == pytest.approx(-0.75)
    assert s.held.largest_fall_trough_date == D0 + timedelta(days=3 * 365)
    assert s.share_of_days_holding == 0.6
    assert s.held_costs_note == HELD_COSTS_NOTE
    assert s.transaction_cost_bps == 5 and s.slippage_bps == 5


def test_finished_trades_median_best_worst_and_concentration():
    s = build_summary(_result(EQUITY, HELD, TRADES))
    assert (s.trades.finished, s.trades.gained, s.trades.lost) == (3, 2, 1)
    assert s.trades.median_return == 1.5
    assert s.trades.best.return_pct == 2.0 and s.trades.worst.return_pct == -0.5
    # (ln 3 + ln 2.5) / ln 6: checkable from the trade log alone.
    assert s.concentration == pytest.approx((math.log(3) + math.log(2.5)) / math.log(6))
    assert [t.return_pct for t in s.two_best] == [2.0, 1.5]
    assert s.open_trade is None
    assert s.in_stock_at_end is False and s.in_stock_or_cash_since == TRADES[-1].exit_date


def test_REGRESSION_a_position_open_on_the_last_bar_is_not_a_finished_trade():
    """The engine logs a position still held on the last bar as a trade
    closed that day. It is reported apart, and the counts leave it out."""
    last = EQUITY[-1].date
    trades = TRADES + [_trade(D0 + timedelta(days=1750), last, 0.3)]
    s = build_summary(_result(EQUITY, HELD, trades, weights=1.0))
    assert s.trades.finished == 3
    assert s.open_trade.entry_date == D0 + timedelta(days=1750) and s.open_trade.return_so_far == 0.3
    assert s.in_stock_at_end is True and s.in_stock_or_cash_since == D0 + timedelta(days=1750)


def test_by_calendar_year_rule_against_held_and_years_trailed():
    equity = [CurvePoint(date=date(2020, 1, 2), value=100), CurvePoint(date=date(2020, 12, 31), value=110),
              CurvePoint(date=date(2021, 12, 31), value=99), CurvePoint(date=date(2022, 6, 30), value=120)]
    held = [CurvePoint(date=date(2020, 1, 2), value=100), CurvePoint(date=date(2020, 12, 31), value=120),
            CurvePoint(date=date(2021, 12, 31), value=96), CurvePoint(date=date(2022, 6, 30), value=110)]
    r = _result(equity, held, [])
    r.strategy_json.initial_capital = 100
    s = build_summary(r)
    assert [y.year for y in s.years] == [2020, 2021, 2022]
    assert s.years[0].rule == pytest.approx(0.10) and s.years[0].held == pytest.approx(0.20)
    assert s.years[1].rule == pytest.approx(-0.10) and s.years[1].held == pytest.approx(-0.20)
    assert s.years_trailed == 1 and s.years_level == 0
    assert [y.partial for y in s.years] == [False, False, True]   # 2022 ends in June


def test_REGRESSION_a_year_fully_in_the_stock_is_level_not_trailed():
    """On NVDA's real 200-day result, 2016, 2017 and 2024 were held all year
    and "trailed" only by the 0.1% paid in costs: 7 of 11 years said lower
    where 5 were. A year within half a point either way is level."""
    equity = [CurvePoint(date=date(2020, 1, 2), value=100), CurvePoint(date=date(2020, 12, 31), value=129.9),
              CurvePoint(date=date(2021, 12, 31), value=110), CurvePoint(date=date(2022, 12, 30), value=140)]
    held = [CurvePoint(date=date(2020, 1, 2), value=100), CurvePoint(date=date(2020, 12, 31), value=130),
            CurvePoint(date=date(2021, 12, 31), value=130), CurvePoint(date=date(2022, 12, 30), value=150)]
    r = _result(equity, held, [])
    r.strategy_json.initial_capital = 100
    s = build_summary(r)
    # 2020: 29.9% against 30.0%, level. 2021: -15.3% against 0%, trailed.
    # 2022: +27.3% against +15.4%, higher.
    assert s.years_trailed == 1 and s.years_level == 1


def test_a_rule_that_never_trades_says_so_instead_of_inventing_figures():
    flat = _curve([10_000] * 4, step=365)
    s = build_summary(_result(flat, HELD[:4], []))
    assert s.trades.finished == 0 and s.trades.median_return is None and s.trades.best is None
    assert "trades" in s.unavailable and "concentration" in s.unavailable
    assert s.concentration is None and s.two_best == []
    assert s.in_stock_at_end is False and s.in_stock_or_cash_since == D0
    assert s.rule.largest_fall == 0.0 and s.rule.largest_fall_trough_date is None


def test_one_trade_gives_no_concentration_figure():
    s = build_summary(_result(EQUITY, HELD, TRADES[:1]))
    assert s.concentration is None and s.unavailable["concentration"] == "Fewer than two finished trades."


def test_a_rule_that_lost_gives_no_concentration_figure():
    down = _curve([10_000, 9_000, 8_000], step=365)
    s = build_summary(_result(down, HELD[:3], TRADES[:2]))
    assert s.concentration is None and "did not grow" in s.unavailable["concentration"]


def test_no_held_line_leaves_the_held_side_empty_with_a_reason():
    s = build_summary(_result(EQUITY, [], TRADES))
    assert s.held is None and "held" in s.unavailable
    assert s.years_trailed is None and all(y.held is None for y in s.years)


def test_more_than_one_stock_has_no_summary():
    assert build_summary(_result(EQUITY, [], TRADES, universe=("NVDA", "AMD"))) is None


@pytest.mark.asyncio
async def test_a_summary_that_fails_never_fails_the_backtest(monkeypatch, caplog):
    import logging
    from tests.test_backtest_short_period_audit import _engine, _prices, _strategy as _s
    from app.services.backtester import summary as summary_module

    def broken(result):
        raise ValueError("boom")

    monkeypatch.setattr(summary_module, "build_summary", broken)
    caplog.set_level(logging.ERROR, logger="app.services.backtester.engine")
    frames = {"AAA": _prices(3), "BBB": _prices(4)}
    result = await _engine(frames).run(MagicMock(), _s(date(2025, 6, 2), 50))
    assert result.summary is None and result.equity_curve
    assert any("backtest summary failed" in r.getMessage() and r.levelno >= logging.WARNING for r in caplog.records)


@pytest.mark.asyncio
async def test_the_engine_attaches_the_summary_and_it_agrees_with_the_result():
    from tests.test_backtest_short_period_audit import _engine, _prices, _strategy as _s
    frames = {"AAA": _prices(3), "BBB": _prices(4)}
    result = await _engine(frames).run(MagicMock(), _s(date(2025, 6, 2), 50))
    s = result.summary
    assert s is not None and s.symbol == "AAA"
    assert s.first_date == result.equity_curve[0].date and s.last_date == result.equity_curve[-1].date
    assert s.rule.ending_value == pytest.approx(result.equity_curve[-1].value)
    assert s.held.ending_value == pytest.approx(result.buy_and_hold_curve[-1].value)
    open_ = 1 if s.open_trade else 0
    assert s.trades.finished + open_ == len(result.trade_log)
    assert s.in_stock_at_end == ((result.current_weights or {}).get("AAA", 0) > 0)
    # One yearly rate in the response: the engine's.
    assert s.rule.yearly_rate == result.metrics.annualized_return
    assert s.held.yearly_rate == result.metrics.buy_and_hold_annualized_return
