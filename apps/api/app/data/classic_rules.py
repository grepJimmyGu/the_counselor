"""Slice L5: the published rules the classic-rules table runs on one stock.

Each rule here was checked against its source and runs exactly in the
engine. A rule that could not be verified, or that the engine cannot run
exactly, is not here (DROPPED below says which and why). The order is fixed
and is not by result.

Only a rule's numbers and its citation are recorded here, never text from
the source.
"""
from __future__ import annotations

from dataclasses import dataclass
from typing import Any, Dict, List, Optional

BLL = ("Brock, W., Lakonishok, J. & LeBaron, B. (1992). Simple Technical Trading Rules and the Stochastic "
       "Properties of Stock Returns. Journal of Finance 47(5), 1731-1764. Variable-length moving average "
       "rule ({fast}, {slow}, 0): fast average, slow average, no band.")
BLL_CHECKED = ("Rule list checked in Sullivan, Timmermann & White (1999), Data-Snooping, Technical Trading Rule "
               "Performance, and the Bootstrap, Journal of Finance 54(5), Appendix A.2: BLL's moving averages pair "
               "a fast average of 1, 2 or 5 days with a slow one of 50, 150 or 200, with no band or a 1% band.")
BLL_DIFFERS = ("Tested on the Dow Jones Industrial Average's daily closes, 1897-1986. A sell signal there can be "
               "read as a short sale or as being out of the market; here it is cash, the reading Sullivan, "
               "Timmermann & White attribute to BLL (p. 1741). The 1% band versions are not run here.")

CONNORS = ("Connors, L. & Alvarez, C. (2008). Short Term Trading Strategies That Work. TradingMarkets "
           "Publishing. The 2-period RSI strategy.")
CONNORS_CHECKED = ("Numbers checked against StockCharts ChartSchool's account of Connors' rule (200-day simple "
                   "average as the trend filter; buy on RSI(2) under 5, which tested better than under 10; exit on "
                   "a close above the 5-day simple average; no stop). The book itself was not read.")
CONNORS_DIFFERS = ("Connors tested stocks and the S&P 500 from 1995 to 2007 and entered just before the close; "
                   "here the signal is taken at the close. The engine loads about 174 sessions before the test "
                   "for this rule type, so the 200-day average, and with it the rule, can enter only about five "
                   "weeks into the test.")


@dataclass(frozen=True)
class ClassicRule:
    id: str
    name: str
    sentence: str                 # "{symbol}" is replaced
    source: str
    checked: str
    differs: Optional[str]
    strategy_type: str
    rules: List[Dict[str, Any]]
    exit_rules: Optional[List[Dict[str, Any]]] = None
    # A paper bot runs only the four rule-test types (services/paper_bots.RULES).
    paper_bot: bool = False
    # The rule-test screen's template when the rule is one of its four.
    rule_test: Optional[str] = None


def _average(slow: int) -> ClassicRule:
    return ClassicRule(
        id=f"bll-1-{slow}", name=f"Above its {slow}-day average",
        sentence=f"Hold {{symbol}} while its close is above its {slow}-day average; otherwise hold cash.",
        source=BLL.format(fast=1, slow=slow), checked=BLL_CHECKED, differs=BLL_DIFFERS,
        strategy_type="moving_average_filter", rules=[{"lookback_days": slow}],
        paper_bot=True, rule_test="k2-above-average",
    )


def _cross(fast: int, slow: int) -> ClassicRule:
    return ClassicRule(
        id=f"bll-{fast}-{slow}", name=f"{fast}-day average above the {slow}-day",
        sentence=f"Hold {{symbol}} while its {fast}-day average is above its {slow}-day average; otherwise hold cash.",
        source=BLL.format(fast=fast, slow=slow), checked=BLL_CHECKED, differs=BLL_DIFFERS,
        strategy_type="moving_average_crossover", rules=[{"fast_window": fast, "slow_window": slow}],
        paper_bot=True, rule_test="k2-average-cross",
    )


CLASSIC_RULES: List[ClassicRule] = [
    _average(200),
    _average(150),
    _average(50),
    _cross(5, 150),
    _cross(2, 200),
    ClassicRule(
        id="connors-rsi2-pullback", name="Pullback in an uptrend",
        sentence=("Buy {symbol} at a close above its 200-day average with its 2-day RSI under 5; "
                  "sell at the first close above its 5-day average."),
        source=CONNORS, checked=CONNORS_CHECKED, differs=CONNORS_DIFFERS,
        strategy_type="custom_build",
        rules=[
            {"primitive_id": "price_above_ma", "primitive_params": {"period": 200}, "operator": "is_true"},
            {"primitive_id": "rsi", "primitive_params": {"period": 2}, "operator": "lt", "threshold": 5,
             "logic_with_prior": "AND"},
        ],
        exit_rules=[{"primitive_id": "price_above_ma", "primitive_params": {"period": 5}, "operator": "is_true"}],
        # A bot cannot run a custom_build rule (and its daily judgement reads
        # only the four rule-test types), so this row offers no bot.
        paper_bot=False, rule_test=None,
    ),
]

# Considered and not run, with the reason (Slice L5, 2026-12-28).
DROPPED: List[Dict[str, str]] = [
    {"rule": "Golden cross (50-day above the 200-day)",
     "reason": "No source with the 50 and 200 numbers could be verified; BLL did not test 50 against 200."},
    {"rule": "Squeeze breakout (Bollinger)",
     "reason": "No exit is stated in the sources that could be read, so the rule cannot be run as published."},
    {"rule": "MACD above its signal line with a 200-day filter",
     "reason": "No source for the combination; common practice is not a citation."},
    {"rule": "12-month momentum (Moskowitz, Ooi & Pedersen 2012)",
     "reason": ("The paper's rule is the sign of the 12-month return over T-bills with positions scaled by "
                "volatility, on futures; a one-stock 12-month price change leaves out the scaling that makes it "
                "the paper's rule.")},
    {"rule": "Turtle breakout (55-day entry, 20-day exit)",
     "reason": ("The 2N stops and the volatility position sizing are the system, and the engine's breakout exits "
                "on closes, not lows. A plain Donchian channel on closes has no source that could be verified.")},
    {"rule": "ADX above 25 with +DI above -DI (Wilder)",
     "reason": "The engine has no rule for +DI staying above -DI; no new primitive in this slice."},
]
