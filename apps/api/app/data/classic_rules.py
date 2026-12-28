"""Slice L5: the published rules the classic-rules table runs on one stock.

Each rule here has a source that was read and states its numbers: the
original, or a named reference that describes the rule as commonly defined
(decision D18). `checked` says exactly what was read and when, and never
implies the original was read when it was not. Each runs exactly in the
engine. A rule that could not be verified, or that the engine cannot run
exactly, is not here (DROPPED below says which and why). The order is fixed
and is not by result.

Only a rule's numbers and its citation are recorded here, never text from
the source.
"""
from __future__ import annotations

from dataclasses import dataclass
from typing import Any, Dict, List, Optional

READ = "2026-12-28"

BLL = ("Brock, W., Lakonishok, J. & LeBaron, B. (1992). Simple Technical Trading Rules and the Stochastic "
       "Properties of Stock Returns. Journal of Finance 47(5), 1731-1764. Variable-length moving average "
       "rule (1, 200, 0): the price against its 200-day average, no band.")
BLL_CHECKED = (f"Read {READ}: Sullivan, Timmermann & White (1999), Data-Snooping, Technical Trading Rule "
               "Performance, and the Bootstrap, Journal of Finance 54(5), section B and Appendix A.2, which list "
               "BLL's moving-average rules (fast 1, 2 or 5 days against slow 50, 150 or 200, no band or 1%). "
               "BLL's paper itself was not read.")
BLL_DIFFERS = ("Tested on the Dow Jones Industrial Average's daily closes, 1897-1986. A sell signal can be read "
               "as a short sale or as being out of the market; here it is cash, the reading Sullivan, Timmermann "
               "& White attribute to BLL (p. 1741).")

GOLDEN = "Golden cross and death cross, as defined in Wikipedia's article \"Moving average crossover\"."
GOLDEN_CHECKED = (f"Read {READ}: Wikipedia, \"Moving average crossover\" (last edited Nov 19, 2025), which defines "
                  "the golden cross as the 50-day simple moving average crossing the 200-day from below and the "
                  "death cross as the reverse (citing NASDAQ's glossary, not read), and says a crossover is used to "
                  "enter or exit the market. Also read: StockCharts ChartSchool, \"Moving Averages\", which calls the "
                  "bullish crossover a golden cross and gives 50 and 200 days as a medium- to long-term pair.")
GOLDEN_DIFFERS = ("Neither page states a full trading rule; holding from the golden cross to the death cross is the "
                  "crossover read as entry and exit, as the Wikipedia article describes crossovers being used.")

STW = ("Sullivan, R., Timmermann, A. & White, H. (1999). Data-Snooping, Technical Trading Rule Performance, and "
       "the Bootstrap. Journal of Finance 54(5), 1647-1691. Support and resistance rule (the trading range "
       "break of Brock, Lakonishok & LeBaron), n = 50.")
STW_CHECKED = (f"Read {READ}: the paper itself, section C and Appendix A.3: buy when the close exceeds the maximum "
               "over the previous n days, sell when it falls below the minimum over the previous n days; n is "
               "tested at 5, 10, 15, 20, 25, 50, 100, 150, 200 and 250, with and without a fixed holding period.")
STW_DIFFERS = ("Tested on the Dow's daily closes, 1897-1996, so the maximum and minimum are of closes, as here. "
               "The paper names no single preferred window; 50 is one of the ten it tests. Its sell signal can mean a "
               "short sale; here it is cash. No holding period, band or delay is applied.")

MACD = ("MACD (Gerald Appel), 12- and 26-day exponential averages with a 9-day signal line: held while the MACD "
        "line is above its signal line.")
MACD_CHECKED = (f"Read {READ}: Wikipedia, \"MACD\" (last edited Nov 16, 2026), which gives 12, 26 and 9 as the most "
                "commonly used values, the histogram as MACD minus the signal line, and as the standard "
                "interpretation a buy when MACD crosses up through the signal line and a sell when it crosses down. "
                "Also read: StockCharts ChartSchool, \"MACD\", which attributes it to Appel and calls signal-line "
                "crossovers the most common MACD signals.")
MACD_DIFFERS = ("Both pages describe the crossover as how the indicator is commonly read, not as a tested trading "
                "system, and both warn of false signals; Appel's own writing was not read.")

CONNORS = ("Connors, L. & Alvarez, C. (2008). Short Term Trading Strategies That Work. TradingMarkets "
           "Publishing. The 2-period RSI strategy.")
CONNORS_CHECKED = (f"Read {READ}: StockCharts ChartSchool, \"RSI(2)\", an account of Connors' rule (200-day simple "
                   "average as the trend filter; buy on RSI(2) under 5, which tested better than under 10; exit on "
                   "a close above the 5-day simple average; no stop). The book itself was not read.")
CONNORS_DIFFERS = ("Connors tested stocks and the S&P 500 from 1995 to 2007 and entered just before the close; "
                   "here the signal is taken at the close. The engine loads 252 calendar days (about 186 sessions) "
                   "before the test for this rule type, so its 200-day average, and with it the rule, can first "
                   "enter about three weeks (some 14 sessions) into the test.")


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


CLASSIC_RULES: List[ClassicRule] = [
    ClassicRule(
        id="bll-1-200", name="Above its 200-day average",
        sentence="Hold {symbol} while its close is above its 200-day average; otherwise hold cash.",
        source=BLL, checked=BLL_CHECKED, differs=BLL_DIFFERS,
        strategy_type="moving_average_filter", rules=[{"lookback_days": 200}],
        paper_bot=True, rule_test="k2-above-average",
    ),
    ClassicRule(
        id="golden-cross-50-200", name="Golden cross",
        sentence=("Hold {symbol} from the close its 50-day average crosses above its 200-day average until the "
                  "close it crosses below; otherwise hold cash."),
        source=GOLDEN, checked=GOLDEN_CHECKED, differs=GOLDEN_DIFFERS,
        strategy_type="moving_average_crossover", rules=[{"fast_window": 50, "slow_window": 200}],
        paper_bot=True, rule_test="k2-average-cross",
    ),
    ClassicRule(
        id="stw-support-resistance-50", name="50-day breakout",
        sentence=("Buy {symbol} at a close above its highest close of the previous 50 sessions; sell at a close "
                  "below its lowest close of the previous 50."),
        source=STW, checked=STW_CHECKED, differs=STW_DIFFERS,
        # Closes on both sides. The engine's `breakout` type takes its high from
        # daily highs, which is not the paper's rule, so this runs on custom_build.
        strategy_type="custom_build",
        rules=[{"primitive_id": "donchian_breakout", "primitive_params": {"period": 50}, "operator": "is_true"}],
        exit_rules=[{"primitive_id": "price_52w_low_breakdown", "primitive_params": {"lookback": 50},
                     "operator": "fires"}],
        paper_bot=False, rule_test=None,
    ),
    ClassicRule(
        id="macd-signal-12-26-9", name="MACD above its signal line",
        sentence=("Hold {symbol} while its MACD (12- and 26-day exponential averages) is above its 9-day signal "
                  "line; otherwise hold cash."),
        source=MACD, checked=MACD_CHECKED, differs=MACD_DIFFERS,
        strategy_type="custom_build",
        rules=[{"primitive_id": "macd", "primitive_params": {"fast_period": 12, "slow_period": 26,
                                                              "signal_period": 9},
                "operator": "gt", "threshold": 0}],
        paper_bot=False, rule_test=None,
    ),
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
        # A bot cannot run a custom_build rule (deploy refuses it), so this
        # row offers no bot.
        paper_bot=False, rule_test=None,
    ),
]

# Considered and not run, with the reason (Slice L5, 2026-12-28).
DROPPED: List[Dict[str, str]] = [
    {"rule": "Brock, Lakonishok & LeBaron's other moving-average rules (1-50, 1-150, 5-150, 2-200)",
     "reason": ("Same kind of rule as the 200-day row; five of them rise and fall together and do not show "
                "different rules side by side (planner, 2026-12-28).")},
    {"rule": "RSI 30/70 (Wilder 1978)",
     "reason": ("The source read (StockCharts ChartSchool, \"RSI\") gives Wilder's 70 and 30 as overbought and "
                "oversold levels and his other signals, but no buy-below/sell-above rule.")},
    {"rule": "Squeeze breakout (Bollinger)",
     "reason": "No exit is stated in the sources that could be read, so the rule cannot be run as published."},
    {"rule": "MACD above its signal line with a 200-day filter",
     "reason": "No source for the combination; the MACD row runs without the filter."},
    {"rule": "12-month momentum (Moskowitz, Ooi & Pedersen 2012)",
     "reason": ("The paper's rule is the sign of the 12-month return over T-bills with positions scaled by "
                "volatility, on futures; a one-stock 12-month price change leaves out the scaling that makes it "
                "the paper's rule.")},
    {"rule": "Turtle breakout (55-day entry, 20-day exit)",
     "reason": ("The 2N stops and the volatility position sizing are the system. The breakout row is the "
                "support-and-resistance rule of Sullivan, Timmermann & White instead.")},
    {"rule": "ADX above 25 with +DI above -DI (Wilder)",
     "reason": "The engine has no rule for +DI staying above -DI; no new primitive in this slice."},
]
