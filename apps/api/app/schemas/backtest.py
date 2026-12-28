from __future__ import annotations

from datetime import date, datetime
from typing import Optional

from pydantic import BaseModel

from app.schemas.strategy import StrategyJSON


class CurvePoint(BaseModel):
    date: date
    value: float


class TradeLogItem(BaseModel):
    symbol: str
    entry_date: date
    exit_date: date
    entry_price: float
    exit_price: float
    return_pct: float
    holding_period_days: int


class AnnualReturnItem(BaseModel):
    year: int
    return_pct: float


class MonthlyReturnItem(BaseModel):
    year: int
    month: int
    return_pct: float


class BacktestMetrics(BaseModel):
    total_return: float
    annualized_return: float
    annualized_volatility: float
    sharpe_ratio: float
    sortino_ratio: float
    max_drawdown: float
    calmar_ratio: float
    win_rate: float
    number_of_trades: int
    average_trade_return: float
    best_trade: float
    worst_trade: float
    average_holding_period: float
    benchmark_total_return: float
    excess_return_vs_benchmark: float
    alpha_vs_benchmark: float
    beta_vs_benchmark: float
    turnover: float
    time_in_market: float
    # Extended trade diagnostics
    profit_factor: Optional[float] = None
    avg_winner: Optional[float] = None
    avg_loser: Optional[float] = None
    median_trade_return: Optional[float] = None
    longest_winning_streak: Optional[int] = None
    longest_losing_streak: Optional[int] = None
    # Buy-and-hold comparison
    buy_and_hold_return: Optional[float] = None
    buy_and_hold_annualized_return: Optional[float] = None


class BacktestRunRequest(BaseModel):
    strategy_json: StrategyJSON
    # Stage 3: set to the template_id (a string) when running a pre-built template.
    # Custom/chat-built strategies leave this null. The gating dep skips universe
    # + history caps when template_id is present (templates are unlimited).
    template_id: Optional[str] = None


class SummaryLeg(BaseModel):
    """One line of the comparison: the rule, or the stock held throughout."""
    ending_value: float
    yearly_rate: Optional[float] = None
    # "engine": the engine's own annualised figure (the stored metrics);
    # "summary": worked out here because the engine had none.
    yearly_rate_source: Optional[str] = None
    # Deepest drop from a running high, as a negative fraction (-0.418).
    largest_fall: Optional[float] = None
    largest_fall_peak_date: Optional[date] = None
    largest_fall_trough_date: Optional[date] = None


class SummaryTrade(BaseModel):
    entry_date: date
    exit_date: date
    return_pct: float


class SummaryOpenTrade(BaseModel):
    """A position still held on the last bar: not a finished trade."""
    entry_date: date
    return_so_far: float


class SummaryTrades(BaseModel):
    """Finished trades only (`open_trade` is separate)."""
    finished: int
    gained: int
    lost: int                       # returned zero or less, after costs
    median_return: Optional[float] = None
    best: Optional[SummaryTrade] = None
    worst: Optional[SummaryTrade] = None


class SummaryYear(BaseModel):
    year: int
    rule: float
    held: Optional[float] = None
    # The test covers only part of this calendar year.
    partial: bool = False


class BacktestSummary(BaseModel):
    """A plain summary of a one-stock test (Slice K2). Arithmetic on this
    result only; see app/services/backtester/summary.py. A None figure has
    its reason in `unavailable` under the same key."""
    symbol: str
    first_date: date
    last_date: date
    starting_value: float
    rule: SummaryLeg
    held: Optional[SummaryLeg] = None
    share_of_days_holding: float
    trades: SummaryTrades
    open_trade: Optional[SummaryOpenTrade] = None
    two_best: list[SummaryTrade] = []
    # The two best finished trades' share of the rule's growth:
    # (ln(1+r1) + ln(1+r2)) / ln(ending / starting). Above 1 when the other
    # trades lost overall.
    concentration: Optional[float] = None
    years: list[SummaryYear] = []
    # Years the rule ended more than half a point below holding, and years
    # within half a point either way (a year fully in the stock differs
    # from holding only by its costs).
    years_trailed: Optional[int] = None
    years_level: Optional[int] = None
    in_stock_at_end: bool
    in_stock_or_cash_since: date
    transaction_cost_bps: float
    slippage_bps: float
    held_costs_note: str
    unavailable: dict[str, str] = {}


class BacktestResult(BaseModel):
    backtest_id: str
    strategy_json: StrategyJSON
    metrics: BacktestMetrics
    equity_curve: list[CurvePoint]
    benchmark_curve: list[CurvePoint]
    buy_and_hold_curve: list[CurvePoint] = []
    drawdown_curve: list[CurvePoint]
    trade_log: list[TradeLogItem]
    annual_returns: list[AnnualReturnItem]
    monthly_returns: list[MonthlyReturnItem]
    warnings: list[str]
    created_at: Optional[datetime] = None
    # Which methodology produced these numbers. `None` means the result
    # predates versioning — see BACKTEST_ENGINE_VERSION in the engine for
    # what changed. Deliberately NOT defaulted to the current version:
    # stored payloads without the key would then claim to be current, which
    # is the one thing this field exists to prevent.
    engine_version: Optional[str] = None
    # Today's target allocation — the last row of the engine's weights matrix.
    # {"NVDA": 1.0} means the strategy says hold NVDA right now; {"NVDA": 0.0}
    # means be in cash.
    #
    # Every "what does my strategy say today" surface has been INFERRING this
    # from `trade_log`, because the matrix never left the engine. The signal
    # cron's single-asset branch reads the last CLOSED trade and calls you
    # long if it had duration and non-zero P&L — so a strategy that went to
    # cash two months ago still reports LONG. This field is the real answer.
    #
    # None for results computed before this field existed, and for an empty
    # frame. An all-zero row is a meaningful answer (fully in cash) and is
    # returned as-is rather than collapsed to None.
    current_weights: Optional[dict[str, float]] = None
    # A plain summary for a one-stock test (Slice K2); None for anything
    # else and for results stored before it existed.
    summary: Optional[BacktestSummary] = None
