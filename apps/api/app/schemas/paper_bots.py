"""Request and response shapes for /api/paper-bots (K3a)."""
from __future__ import annotations

from typing import Dict, List, Literal, Optional

from pydantic import BaseModel, Field

from app.services.paper_bots import DEFAULT_STARTING_CASH, MAX_STARTING_CASH, MIN_STARTING_CASH

PaperRule = Literal["moving_average_filter", "moving_average_crossover", "rsi_mean_reversion", "breakout"]


class PaperBotCreate(BaseModel):
    symbol: str = Field(..., min_length=1, max_length=16)
    # Any string, so a rule outside the four is a plain 400, not a 422.
    rule: str
    # Per rule: moving_average_filter {window}; moving_average_crossover
    # {fast_window, slow_window}; rsi_mean_reversion {window, buy_below,
    # sell_above}; breakout {entry_window, exit_window}. Missing ones take the
    # defaults. Whole numbers.
    params: Dict[str, float] = Field(default_factory=dict)
    starting_cash: float = Field(DEFAULT_STARTING_CASH, ge=MIN_STARTING_CASH, le=MAX_STARTING_CASH)


class PaperBotSummary(BaseModel):
    id: str
    symbol: str
    rule: str
    params: Dict[str, int]
    rule_in_words: str
    status: Literal["running", "paused", "stopped"]
    reason: Optional[str] = None
    starting_cash: float
    first_session: str                       # ISO date: the first close judged
    last_judged_session: Optional[str] = None
    value: float                             # at the last judged close; starting cash before the first
    change: float                            # value / starting cash - 1
    holding: Literal["in", "out"]            # after the last judged close
    unseen_fills: int
    created_at: str
    # K3b, for the phone's row and states:
    held_value: Optional[float] = None       # the starting cash bought at the first close and held
    held_change: Optional[float] = None      # held_value / starting cash - 1
    # A running bot owed a session whose close has passed but is not judged
    # yet (the job runs after 6:30 pm New York time, or the price is late):
    # that session's ISO date. Null when nothing is owed.
    waiting_on: Optional[str] = None


class PaperBotList(BaseModel):
    bots: List[PaperBotSummary]
    unseen_fills: int                        # across all of the caller's bots
    running: int
    max_running: int


class PaperBotDayView(BaseModel):
    session_date: str
    desired: Literal["in", "out"]
    close: float                             # raw close
    shares: float
    cash: float
    value: float
    held_value: float                        # the starting cash bought at the first close and held


class PaperBotFillView(BaseModel):
    session_date: str
    side: Literal["buy", "sell"]
    shares: float
    price: float                             # raw close of the session: the fill
    cost: float
    cash_after: float
    shares_after: float
    next_open: Optional[float] = None        # the next session's raw open, once known
    seen: bool


class BacktestComparison(BaseModel):
    """The engine's backtest of the same rule over the same sessions, computed
    on request and not stored."""
    start: str
    end: str
    backtest_value: float
    bot_value: float
    note: str


class PaperBotDetail(PaperBotSummary):
    days: List[PaperBotDayView]
    fills: List[PaperBotFillView]
    costs_paid: float
    fill_basis: str                          # how fills, splits and dividends are handled
    comparison: Optional[BacktestComparison] = None
    comparison_unavailable: Optional[str] = None
