"""A plain summary of one single-stock backtest, for a person reading it.

Slice K2 ("Test a rule"): the phone states the outcome as facts beside simply
holding the stock, with the facts that keep it honest. Everything here is
arithmetic on the engine's own result (curves, trade log, final weights);
nothing is fetched, forecast or judged.

Every figure that cannot be computed honestly is None, with the reason in
`unavailable` under the same key, never a made-up number:

- no buy-and-hold curve (more than one stock): the held side is None;
- no finished trade: no median, best or worst;
- fewer than two finished trades, or a rule that did not grow: no
  concentration figure.

Two things the engine's result does not say plainly, said here:

- The engine logs a position still held on the last bar as a trade closed
  that day. It is not a finished trade: it is reported as `open_trade`, and
  the finished-trade counts leave it out.
- The held line carries no trading costs (the engine prices it as a plain
  buy on the first day). `held_costs_note` says so.
"""
from __future__ import annotations

import math
from datetime import date
from statistics import median
from typing import Dict, List, Optional, Sequence, Tuple

from app.schemas.backtest import (
    BacktestResult,
    CurvePoint,
    SummaryLeg,
    SummaryOpenTrade,
    SummaryTrade,
    SummaryTrades,
    SummaryYear,
    BacktestSummary,
)

HELD_COSTS_NOTE = "The held line has no trading costs; the rule's line pays them on every trade."
# A calendar year counts as trailing only when the rule ended it more than
# this far below holding; within it either way, the two are level. A year in
# the stock throughout trails only by its costs (about 0.1%), and counting it
# called the rule lower in years it simply matched (7 of 11 for NVDA's 200-day
# rule against an honest 5).
LEVEL_POINTS = 0.005


def _yearly_rate(start: float, end: float, first: date, last: date) -> Optional[float]:
    days = (last - first).days
    if start <= 0 or end <= 0 or days <= 0:
        return None
    return (end / start) ** (365.25 / days) - 1.0


def _largest_fall(curve: Sequence[CurvePoint]) -> Tuple[Optional[float], Optional[date], Optional[date]]:
    """(fall as a negative fraction, peak date, trough date) of the deepest
    drop from a running high. (0.0, None, None) for a curve that never fell."""
    if not curve:
        return None, None, None
    peak_value, peak_date = curve[0].value, curve[0].date
    worst, worst_peak, worst_trough = 0.0, None, None
    for point in curve:
        if point.value > peak_value:
            peak_value, peak_date = point.value, point.date
        elif peak_value > 0:
            fall = point.value / peak_value - 1.0
            if fall < worst:
                worst, worst_peak, worst_trough = fall, peak_date, point.date
    return worst, worst_peak, worst_trough


def _leg(curve: Sequence[CurvePoint], start: float, engine_rate: Optional[float]) -> SummaryLeg:
    """One line. Its yearly rate is the engine's own annualised figure when
    there is one, so the phone, the website and the stored metrics never
    disagree; worked out here only where the engine has none."""
    first, last = curve[0], curve[-1]
    fall, peak, trough = _largest_fall(curve)
    if engine_rate is not None and math.isfinite(engine_rate):
        rate, source = engine_rate, "engine"
    else:
        rate, source = _yearly_rate(start, last.value, first.date, last.date), "summary"
    return SummaryLeg(
        ending_value=last.value,
        yearly_rate=rate,
        yearly_rate_source=source if rate is not None else None,
        largest_fall=fall,
        largest_fall_peak_date=peak,
        largest_fall_trough_date=trough,
    )


def _year_returns(curve: Sequence[CurvePoint], start: float) -> Dict[int, float]:
    """Each calendar year's return, from the previous year's last value (the
    starting capital for the first year)."""
    out: Dict[int, float] = {}
    base = start
    year_end: Dict[int, float] = {}
    for point in curve:
        year_end[point.date.year] = point.value
    for year in sorted(year_end):
        if base > 0:
            out[year] = year_end[year] / base - 1.0
        base = year_end[year]
    return out


def build_summary(result: BacktestResult) -> Optional[BacktestSummary]:
    """The summary for a one-stock result; None for anything else."""
    strategy = result.strategy_json
    if len(strategy.universe) != 1 or not result.equity_curve:
        return None
    symbol = strategy.universe[0].upper()
    start = float(strategy.initial_capital)
    curve = result.equity_curve
    first_date, last_date = curve[0].date, curve[-1].date
    unavailable: Dict[str, str] = {}

    metrics = result.metrics
    rule = _leg(curve, start, metrics.annualized_return)
    held: Optional[SummaryLeg] = None
    held_curve = result.buy_and_hold_curve
    if held_curve:
        held = _leg(held_curve, start, metrics.buy_and_hold_annualized_return)
    else:
        unavailable["held"] = "No held-throughout line for this test."

    # Finished trades, and the one still open on the last bar, if any.
    in_stock = bool(result.current_weights and (result.current_weights.get(symbol) or 0.0) > 0)
    trades = list(result.trade_log)
    open_trade: Optional[SummaryOpenTrade] = None
    if in_stock and trades and trades[-1].exit_date == last_date:
        last = trades.pop()
        open_trade = SummaryOpenTrade(entry_date=last.entry_date, return_so_far=last.return_pct)
    finished = trades

    returns = [t.return_pct for t in finished]
    best = max(finished, key=lambda t: t.return_pct) if finished else None
    worst = min(finished, key=lambda t: t.return_pct) if finished else None
    if not finished:
        unavailable["trades"] = "The rule finished no trade in this period."

    def as_trade(t) -> SummaryTrade:
        return SummaryTrade(entry_date=t.entry_date, exit_date=t.exit_date, return_pct=t.return_pct)

    # Concentration: the two best finished trades' share of the rule's
    # growth, in log terms so it can be checked from the trade log alone:
    # (ln(1+r1) + ln(1+r2)) / ln(end/start). Above 1 when the other trades
    # lost overall.
    concentration: Optional[float] = None
    two_best: List[SummaryTrade] = []
    growth = math.log(rule.ending_value / start) if rule.ending_value > 0 and start > 0 else 0.0
    if len(finished) < 2:
        unavailable["concentration"] = "Fewer than two finished trades."
    elif growth <= 0:
        unavailable["concentration"] = "The rule did not grow over the period."
    else:
        top = sorted(finished, key=lambda t: t.return_pct, reverse=True)[:2]
        two_best = [as_trade(t) for t in top]
        concentration = sum(math.log1p(t.return_pct) for t in top) / growth

    # Calendar years, rule against held.
    years: List[SummaryYear] = []
    years_trailed: Optional[int] = None
    years_level: Optional[int] = None
    rule_years = _year_returns(curve, start)
    if held_curve:
        held_years = _year_returns(held_curve, start)
        for year in sorted(rule_years):
            # A year the test covers only part of: it starts after the first
            # week of January or ends before Christmas week.
            partial = (year == first_date.year and first_date > date(year, 1, 7)) or (
                year == last_date.year and last_date < date(year, 12, 24))
            years.append(SummaryYear(year=year, rule=rule_years[year], held=held_years.get(year),
                                     partial=partial))
        compared = [y for y in years if y.held is not None]
        years_trailed = sum(1 for y in compared if y.rule < y.held - LEVEL_POINTS)
        years_level = sum(1 for y in compared if abs(y.rule - y.held) <= LEVEL_POINTS)
    else:
        years = [SummaryYear(year=y, rule=r, held=None, partial=False) for y, r in sorted(rule_years.items())]
        unavailable["years_trailed"] = "No held-throughout line for this test."
        unavailable["years_level"] = "No held-throughout line for this test."

    # In the stock or in cash at the end, and since when.
    if open_trade is not None:
        since = open_trade.entry_date
    elif finished:
        since = finished[-1].exit_date
    else:
        since = first_date

    return BacktestSummary(
        symbol=symbol,
        first_date=first_date,
        last_date=last_date,
        starting_value=start,
        rule=rule,
        held=held,
        share_of_days_holding=float(result.metrics.time_in_market),
        trades=SummaryTrades(
            finished=len(finished),
            gained=sum(1 for r in returns if r > 0),
            lost=sum(1 for r in returns if r <= 0),
            median_return=median(returns) if returns else None,
            best=as_trade(best) if best else None,
            worst=as_trade(worst) if worst else None,
        ),
        open_trade=open_trade,
        two_best=two_best,
        concentration=concentration,
        years=years,
        years_trailed=years_trailed,
        years_level=years_level,
        in_stock_at_end=in_stock,
        in_stock_or_cash_since=since,
        transaction_cost_bps=float(strategy.transaction_cost_bps),
        slippage_bps=float(strategy.slippage_bps),
        held_costs_note=HELD_COSTS_NOTE,
        unavailable=unavailable,
    )
