"""Slice L5: the strategies the engine-regression test replays.

`tests/fixtures/engine_golden_l5.json` holds what `main` (df3e742, before
`custom_build` exit rules existed) returned for each of these on the
synthetic bars below. `test_engine_golden.py` runs them again and asserts the
equity curve, the trades and the metrics are identical.

Regenerate only on purpose, and never in the same change as an engine edit:
  uv run --python 3.12 --with-requirements requirements.txt \\
    python -m tests.engine_golden_cases --write
"""
from __future__ import annotations

import asyncio
import hashlib
import json
import math
import random
import sys
from datetime import date, datetime, timedelta
from pathlib import Path
from typing import Any, Dict, List

FIXTURE = Path(__file__).parent / "fixtures" / "engine_golden_l5.json"
SYMBOLS = ("AAA", "BBB", "CCC", "DDD", "EEE", "SPY", "TLT")
START, END = date(2017, 1, 3), date(2026, 12, 24)


def seed_bars(db) -> None:
    from app.models.price_bar import PriceBar

    rng = random.Random(20261228)
    for i, sym in enumerate(SYMBOLS):
        d, c = date(2015, 6, 1), 40.0 + 10 * i
        drift, vol = 0.0002 + 0.0001 * i, 0.012 + 0.003 * i
        while d <= END:
            if d.weekday() < 5:
                r = rng.gauss(drift, vol)
                o = c
                c = c * math.exp(r)
                hi, lo = max(o, c) * (1 + abs(rng.gauss(0, vol / 2))), min(o, c) * (1 - abs(rng.gauss(0, vol / 2)))
                split = 2.0 if (sym == "BBB" and d == date(2021, 6, 1)) else 1.0
                div = 0.25 if (sym == "CCC" and d.month in (3, 6, 9, 12) and d.day <= 7 and d.weekday() == 0) else 0.0
                db.add(PriceBar(symbol=sym, trading_date=d, open=o, high=hi, low=lo, close=c, adjusted_close=c,
                                volume=float(1_000_000 + rng.randint(0, 900_000)), dividend_amount=div,
                                split_coefficient=split, source="test", fetched_at=datetime(2026, 12, 24)))
            d += timedelta(days=1)
    db.commit()


def _base(**kw) -> Dict[str, Any]:
    out = {"strategy_name": kw.pop("name", "golden"), "benchmark": "SPY", "start_date": START.isoformat(),
           "end_date": END.isoformat(), "initial_capital": 10000, "rebalance_frequency": "daily",
           "position_sizing": {"method": "equal_weight"}}
    out.update(kw)
    return out


def cases() -> Dict[str, Dict[str, Any]]:
    five = ["AAA", "BBB", "CCC", "DDD", "EEE"]
    c: Dict[str, Dict[str, Any]] = {
        # The four rule-test templates exactly as the phone sends them (k2-*).
        "k2-above-average": _base(strategy_type="moving_average_filter", universe=["AAA"],
                                  rules=[{"lookback_days": 200}]),
        "k2-average-cross": _base(strategy_type="moving_average_crossover", universe=["AAA"],
                                  rules=[{"fast_window": 50, "slow_window": 200}]),
        "k2-rsi": _base(strategy_type="rsi_mean_reversion", universe=["BBB"],
                        rules=[{"lookback_days": 14, "threshold": 30}, {"lookback_days": 14, "threshold": 60}]),
        "k2-breakout": _base(strategy_type="breakout", universe=["BBB"],
                             rules=[{"entry_window": 60, "exit_window": 20}]),
        # Every other strategy type the engine runs from prices alone.
        "moving_average_filter-monthly": _base(strategy_type="moving_average_filter", universe=["CCC"],
                                               rebalance_frequency="monthly", rules=[{"lookback_days": 100}]),
        "static_allocation": _base(strategy_type="static_allocation", universe=["AAA", "TLT"],
                                   rebalance_frequency="monthly",
                                   position_sizing={"method": "fixed_weight", "weights": {"AAA": 0.6, "TLT": 0.4}}),
        "momentum_rotation": _base(strategy_type="momentum_rotation", universe=five, rebalance_frequency="monthly",
                                   rules=[{"ranking_lookback_days": 126, "top_n": 2}]),
        "cross_sectional_momentum": _base(strategy_type="cross_sectional_momentum", universe=five,
                                          rebalance_frequency="monthly",
                                          rules=[{"formation_period_days": 252, "skip_period_days": 21, "top_n": 2}]),
        "time_series_momentum": _base(strategy_type="time_series_momentum", universe=["AAA", "DDD"],
                                      rebalance_frequency="monthly", rules=[{"lookback_days": 252}]),
        "short_term_reversal": _base(strategy_type="short_term_reversal", universe=five,
                                     rebalance_frequency="weekly", rules=[{"formation_period_days": 5, "top_n": 2}]),
        "sector_rotation": _base(strategy_type="sector_rotation", universe=five, rebalance_frequency="monthly",
                                 rules=[{"formation_period_days": 126, "top_n": 3}]),
        "dual_momentum": _base(strategy_type="dual_momentum", universe=["AAA", "EEE", "TLT"],
                               rebalance_frequency="monthly", rules=[{"formation_period_days": 252}]),
        "low_volatility": _base(strategy_type="low_volatility", universe=five, rebalance_frequency="monthly",
                                rules=[{"lookback_days": 63, "top_n": 2}]),
        "bollinger_mean_reversion": _base(strategy_type="bollinger_mean_reversion", universe=["CCC"],
                                          rules=[{"lookback_days": 20, "num_std": 2.0}]),
        "pairs_trading": _base(strategy_type="pairs_trading", universe=["AAA", "BBB"],
                               rules=[{"lookback_days": 60, "zscore_entry": 2.0, "zscore_exit": 0.5}]),
        "portfolio_defensive_overlay": _base(strategy_type="portfolio_defensive_overlay", universe=five,
                                             inherited_universe=five, rebalance_frequency="monthly",
                                             rules=[{"lookback_days": 200}]),
        "portfolio_rotation_overlay": _base(strategy_type="portfolio_rotation_overlay", universe=five,
                                            inherited_universe=five, rebalance_frequency="monthly",
                                            rules=[{"ranking_lookback_days": 126, "top_n": 3}]),
        "portfolio_rebalance_overlay": _base(strategy_type="portfolio_rebalance_overlay", universe=["AAA", "BBB"],
                                             inherited_universe=["AAA", "BBB"], rebalance_frequency="quarterly",
                                             position_sizing={"method": "fixed_weight",
                                                              "weights": {"AAA": 0.5, "BBB": 0.5}}),
        "vol_target-sizing": _base(strategy_type="moving_average_filter", universe=["DDD"],
                                   rules=[{"lookback_days": 200}],
                                   position_sizing={"method": "vol_target", "target_vol_annual": 0.12}),
        # custom_build as it exists before exit rules: one rule, AND, OR, a cross, and a stop ladder.
        "custom_build-one": _base(strategy_type="custom_build", universe=["AAA"],
                                  rules=[{"primitive_id": "price_above_ma", "primitive_params": {"period": 200},
                                          "operator": "is_true"}]),
        "custom_build-and": _base(strategy_type="custom_build", universe=["BBB"], rules=[
            {"primitive_id": "price_above_ma", "primitive_params": {"period": 200}, "operator": "is_true"},
            {"primitive_id": "rsi", "primitive_params": {"period": 2}, "operator": "lt", "threshold": 10,
             "logic_with_prior": "AND"}]),
        "custom_build-or": _base(strategy_type="custom_build", universe=["CCC"], rules=[
            {"primitive_id": "rsi", "primitive_params": {"period": 14}, "operator": "lt", "threshold": 35},
            {"primitive_id": "macd", "operator": "gt", "threshold": 0, "logic_with_prior": "OR"}]),
        "custom_build-ladder": _base(strategy_type="custom_build", universe=["DDD"],
                                     rules=[{"primitive_id": "price_above_ma", "primitive_params": {"period": 50},
                                             "operator": "is_true"}],
                                     risk_management={"exit_ladder": [
                                         {"trigger_pct": -0.08, "action": "sell_all", "label": "Stop"},
                                         {"trigger_pct": 0.20, "action": "sell_all", "label": "Target"}]}),
    }
    return c


def environment() -> Dict[str, str]:
    """Where `exact` holds: the platform and the libraries whose float
    arithmetic the hash depends on."""
    import platform

    import numpy
    import pandas

    return {"numpy": numpy.__version__, "pandas": pandas.__version__,
            "platform": f"{platform.system()}-{platform.machine()}"}


FIELDS = ("equity_curve", "buy_and_hold_curve", "drawdown_curve", "trade_log", "metrics", "annual_returns",
          "monthly_returns", "current_weights")
CURVES = ("equity_curve", "buy_and_hold_curve", "drawdown_curve")
SAMPLE_EVERY = 25


def _digest(result) -> Dict[str, Any]:
    """Two records of one run:
    - `exact`: a hash of every field, bit for bit. Checked where the fixture
      was written (same platform, same numpy and pandas).
    - `values`: the curves every SAMPLE_EVERY sessions plus the last, every
      trade, the metrics and period returns, compared to 1 part in 10^9 on
      any machine. macOS and Linux CI differ in the last digits of some
      rolling sums (seen on bollinger_mean_reversion and
      cross_sectional_momentum, with trades and metrics equal)."""
    payload = result.model_dump(mode="json")
    exact = hashlib.sha256(json.dumps({f: payload.get(f) for f in FIELDS}, sort_keys=True, default=str)
                           .encode()).hexdigest()
    values = {}
    for f in FIELDS:
        v = payload.get(f)
        if f in CURVES and isinstance(v, list):
            v = v[::SAMPLE_EVERY] + v[-1:]
        values[f] = v
    return {"exact": exact, "trades": len(payload.get("trade_log") or []), "values": values}


async def run_all(db) -> Dict[str, Any]:
    from app.schemas.strategy import StrategyJSON
    from app.services.backtester.engine import BacktestEngine

    engine = BacktestEngine()
    out: Dict[str, Any] = {}
    for name, body in cases().items():
        try:
            out[name] = _digest(await engine.run(db, StrategyJSON(**body), persist=False))
        except Exception as exc:  # recorded, so a case that cannot run is visible
            out[name] = {"error": f"{type(exc).__name__}: {str(exc)[:160]}"}
    return out


def fresh_db():
    from sqlalchemy import create_engine
    from sqlalchemy.orm import sessionmaker
    from sqlalchemy.pool import StaticPool

    from app.db.migrations import run_startup_migrations
    from app.db.session import Base
    import app.models  # noqa: F401 — every table

    eng = create_engine("sqlite://", connect_args={"check_same_thread": False}, poolclass=StaticPool, future=True)
    Base.metadata.create_all(eng)
    run_startup_migrations(eng)
    db = sessionmaker(bind=eng, future=True)()
    seed_bars(db)
    return db


if __name__ == "__main__":
    results = asyncio.run(run_all(fresh_db()))
    for k, v in results.items():
        print(k, v.get("error") or f"{v['trades']} trades")
    if "--write" in sys.argv:
        FIXTURE.write_text(json.dumps({"env": environment(), "cases": results}, sort_keys=True,
                                      separators=(",", ":")) + "\n")
        print("wrote", FIXTURE)
