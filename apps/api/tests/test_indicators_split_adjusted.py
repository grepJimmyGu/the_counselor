"""Indicators are computed on split-adjusted prices and volume.

REGRESSION (production, 2026-12-27): GET /api/signal-primitives/sma/preview
?symbol=NVDA&period=1 returned 751.19 on 2021-07-19 then 186.12 on
2021-07-20 (the 4-for-1 split), and 1208.88 then 121.79 across the 10-for-1
split of 2024-06-10. A 200-day average mixed pre- and post-split prices for
200 sessions; distance to the 52-week high read about -90% for a year; volume
indicators jumped tenfold.

Cause: TechnicalSignalProvider.get_signal_frame computed on the raw
open/high/low/close/volume from PriceDataService.get_price_frame. The
engine's custom rules and the screener snapshot did take the adjusted close,
but kept the raw open/high/low and volume, so range and volume indicators
were wrong there too.

Each test feeds a stock that rises smoothly and splits 10-for-1 in the
middle, stored as the provider sends it: raw prices ten times higher and raw
volume ten times lower before the split, adjusted_close on today's basis,
split_coefficient 10 on the split day. Every indicator must be continuous
across the split.
"""
from __future__ import annotations

import asyncio
from datetime import date

import numpy as np
import pandas as pd
import pytest

from app.services.backtester import technical_signal_providers as tsp
from app.services.backtester.engine import BacktestEngine
from app.services.screener import signal_snapshot_service as snap

N, SPLIT_AT, RATIO = 420, 300, 10.0


def _stored_frame() -> pd.DataFrame:
    days = pd.bdate_range("2023-01-02", periods=N)
    adjusted = 100.0 * 1.001 ** np.arange(N)           # what the stock is worth, today's shares
    before = np.arange(N) < SPLIT_AT
    raw_close = np.where(before, adjusted * RATIO, adjusted)
    raw_volume = np.where(before, 1_000_000 / RATIO, 1_000_000.0)
    split = np.ones(N)
    split[SPLIT_AT] = RATIO
    return pd.DataFrame({
        "open": raw_close * 0.999, "high": raw_close * 1.01, "low": raw_close * 0.99,
        "close": raw_close, "adjusted_close": adjusted, "volume": raw_volume,
        "split_coefficient": split,
    }, index=days)


def _jump(series: pd.Series) -> float:
    """The largest one-day relative change around the split."""
    window = series.iloc[SPLIT_AT - 3: SPLIT_AT + 3].astype(float)
    return float((window / window.shift(1) - 1).abs().max())


CASES = [
    (tsp.SmaSignalProvider, {"period": 200}),
    (tsp.DistanceTo52wHighProvider, {"lookback": 252}),
    (tsp.RocSignalProvider, {"period": 20}),
    (tsp.ObvSignalProvider, {}),
    (tsp.StochSignalProvider, {}),
    (tsp.AnchoredVwapSignalProvider, {"anchor_lookback": 60}),
]


def _check(name: str, series: pd.Series) -> None:
    # Positions are the frame's own: `series` is aligned to all N days.
    assert len(series) == N and series.notna().any(), name
    adjusted = _stored_frame()["adjusted_close"].to_numpy()
    if name == "sma":
        # Below a rising price, never ten times above it: raw, the average
        # after the split is mostly pre-split prices.
        ratio = series.to_numpy()[200:] / adjusted[200:]
        assert np.nanmax(ratio) < 1.0 and np.nanmin(ratio) > 0.8
    elif name == "distance_to_52w_high":
        # A steady rise sits at its high: never the -90% of a split read raw.
        assert series.iloc[30:].min() > -5
    elif name == "roc":
        assert series.iloc[30:].abs().max() < 5     # ~2% a month, never -90%
    elif name == "obv":
        steps = series.diff().iloc[SPLIT_AT - 5: SPLIT_AT + 5].abs()
        assert steps.max() == pytest.approx(1_000_000, rel=0.01)
    elif name == "stoch":
        # A steady rise keeps %K high; pre-split highs in the window against
        # post-split closes would pin it near 0 for 14 days.
        assert series.iloc[SPLIT_AT: SPLIT_AT + 20].min() > 50
    elif name == "anchored_vwap":
        assert _jump(series) < 0.01


@pytest.mark.parametrize("cls, params", CASES)
def test_REGRESSION_the_preview_path_is_continuous_across_a_split(cls, params, monkeypatch):
    frame = _stored_frame()
    provider = cls(**params)

    async def fake_frame(db, symbol, start, end, lookback_days=0):
        return frame

    monkeypatch.setattr(provider._price_svc, "get_price_frame", fake_frame)
    series = asyncio.run(provider.get_signal_frame(None, "TEST", frame.index[0].date(), frame.index[-1].date()))
    _check(cls.name, series.reindex(frame.index))


@pytest.mark.parametrize("cls, params", CASES)
def test_REGRESSION_the_engine_path_is_continuous_across_a_split(cls, params):
    frame = _stored_frame()
    close_matrix = pd.DataFrame({"TEST": frame["adjusted_close"]})
    series = BacktestEngine()._compute_primitive_on_close_matrix(cls(**params), close_matrix, "TEST", {"TEST": frame})
    _check(cls.name, series.reindex(frame.index))


@pytest.mark.parametrize("cls, params", CASES)
def test_REGRESSION_the_screener_snapshot_frame_is_continuous_across_a_split(cls, params):
    frame = _stored_frame()
    _check(cls.name, cls(**params)._compute(snap._engine_frame(frame)).reindex(frame.index))


def test_prices_are_on_the_engines_basis_and_volume_is_split_adjusted_only():
    frame = _stored_frame()
    # A dividend-only day: adjusted_close below close, no split.
    frame.loc[frame.index[10], "adjusted_close"] *= 0.99
    adj = tsp.adjusted_ohlcv(frame)
    ratio = frame["adjusted_close"] / frame["close"]
    for col in ("open", "high", "low", "close"):
        assert np.allclose(adj[col], frame[col] * ratio)
    # Volume moves with the split only: a dividend does not change a share count.
    assert adj["volume"].iloc[10] == pytest.approx(1_000_000)
    assert adj["volume"].iloc[SPLIT_AT - 1] == pytest.approx(1_000_000)
    assert adj["volume"].iloc[-1] == pytest.approx(1_000_000)


def test_a_frame_without_adjustment_columns_is_left_as_it_is():
    frame = _stored_frame().drop(columns=["adjusted_close", "split_coefficient"])
    assert tsp.adjusted_ohlcv(frame).equals(frame)


def test_REGRESSION_the_breakout_strategy_reads_highs_on_the_adjusted_basis():
    """The built-in breakout type compared adjusted closes with the rolling max
    of RAW highs: after a 10-for-1 split the pre-split highs sat ten times
    above the price, and a steadily rising stock never broke out for the
    whole entry window."""
    from app.schemas.strategy import (
        CashManagement, PositionSizing, RiskManagement, StrategyJSON, StrategyRule,
    )
    frame = _stored_frame()
    frame["high"] = frame["close"]          # no upper wick: a steady rise breaks out daily
    close_matrix = pd.DataFrame({"TEST": frame["adjusted_close"]})
    strategy = StrategyJSON(
        strategy_name="Breakout", strategy_type="breakout",
        universe=["TEST"], benchmark="TEST",
        start_date=frame.index[0].date(), end_date=frame.index[-1].date(),
        initial_capital=100_000, rebalance_frequency="daily",
        transaction_cost_bps=0, slippage_bps=0,
        rules=[StrategyRule(entry_window=60, exit_window=20)],
        position_sizing=PositionSizing(method="equal_weight"),
        risk_management=RiskManagement(), cash_management=CashManagement(),
    )
    weights = BacktestEngine()._generate_weights(strategy, close_matrix, {"TEST": frame})
    # Each close is above yesterday's high, so the strategy is in position
    # right after the split too, not 60 sessions later.
    assert weights["TEST"].iloc[SPLIT_AT + 1: SPLIT_AT + 30].min() == 1.0


def test_volume_is_in_todays_shares_when_the_frame_ends_before_a_split(db):
    """A backtest-shaped frame that ends before a later split: volume and
    avg_dollar_volume match a frame that ends today on the days they share.
    Before, volume stayed on the end date's basis, off by the split's ratio."""
    from datetime import datetime as dt
    from app.models.price_bar import PriceBar
    from app.services.price_data_service import PriceDataService

    stored = _stored_frame()
    for day, row in stored.iterrows():
        db.add(PriceBar(symbol="TEST", trading_date=day.date(), open=row.open, high=row.high, low=row.low,
                        close=row.close, adjusted_close=row.adjusted_close, volume=int(row.volume),
                        dividend_amount=0.0, split_coefficient=row.split_coefficient,
                        source="alpha_vantage", fetched_at=dt.utcnow()))
    db.commit()
    svc = PriceDataService()

    async def no_fetch(*args, **kwargs):
        return None

    svc.cache_svc.ensure_history = no_fetch  # type: ignore[assignment]
    first, last = stored.index[0].date(), stored.index[-1].date()
    before_split = stored.index[SPLIT_AT - 20].date()
    whole = asyncio.run(svc.get_price_frame(db, "TEST", first, last))
    early = asyncio.run(svc.get_price_frame(db, "TEST", first, before_split))
    assert early["splits_after_end"].iloc[0] == RATIO and whole["splits_after_end"].iloc[0] == 1.0

    shared = early.index
    vol_whole = tsp.adjusted_ohlcv(whole)["volume"].reindex(shared)
    vol_early = tsp.adjusted_ohlcv(early)["volume"]
    assert np.allclose(vol_early, vol_whole) and np.allclose(vol_early, 1_000_000)
    adv = tsp.AvgDollarVolumeSignalProvider(period=60)
    a = adv._compute(tsp.adjusted_ohlcv(early)).dropna()
    b = adv._compute(tsp.adjusted_ohlcv(whole)).reindex(a.index)
    assert np.allclose(a, b)
