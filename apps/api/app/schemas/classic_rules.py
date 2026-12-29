"""Slice L5: POST /api/classic-rules."""
from __future__ import annotations

from datetime import date, datetime
from typing import Any, Dict, List, Literal, Optional

from pydantic import BaseModel, Field


PeriodId = Literal["6m", "1y", "18m", "3y", "5y", "10y"]


class ClassicRulesRequest(BaseModel):
    symbol: str = Field(..., min_length=1, max_length=16)
    # How far back the table starts (Slice M2a). Omitted: 18 months.
    period: Optional[PeriodId] = None


class ClassicRulePeriod(BaseModel):
    """One period the server offers, in the order to show them."""
    id: PeriodId
    label: str                              # "18 months"


class ClassicRuleTest(BaseModel):
    """What the rule-test screen needs to open this rule."""
    template: Optional[str] = None          # k2-* when it is one of the screen's four
    strategy_type: str
    rules: List[Dict[str, Any]]
    exit_rules: Optional[List[Dict[str, Any]]] = None


class ClassicRuleRow(BaseModel):
    id: str
    name: str
    sentence: str
    source: str
    checked: str
    differs_from_source: Optional[str] = None
    # ran | could_not_run (`reason` says why; the other figures are null)
    status: Literal["ran", "could_not_run"]
    reason: Optional[str] = None
    ending_value: Optional[float] = None
    held_ending_value: Optional[float] = None
    # Deepest fall from a running high, a negative fraction.
    largest_fall: Optional[float] = None
    held_largest_fall: Optional[float] = None
    trades: Optional[int] = None
    share_of_days_in_stock: Optional[float] = None
    in_stock_at_end: Optional[bool] = None
    # Against holding the stock over the same period: above | below | level.
    against_holding: Optional[Literal["above", "below", "level"]] = None
    # True when the rule never held the stock in the period: `note` says "No
    # trade in this period.", `against_holding` is null and the count line
    # counts it as neither above nor below. The ending value is the cash.
    no_trade: bool = False
    note: Optional[str] = None
    paper_bot: bool
    rule_test: ClassicRuleTest


class ClassicRulesView(BaseModel):
    symbol: str
    # The last completed session (New York close): the table is kept until the next.
    session_date: date
    # ready: the rows below. not_run: nothing stored for this session and the
    # caller is signed out. stale: the stored prices end too long ago.
    # too_little_history: under three months to test. not_covered: not a
    # stock on Livermore's list.
    status: Literal["ready", "not_run", "stale", "too_little_history", "not_covered"]
    message: Optional[str] = None
    # The period asked for (Slice M2a) and every period offered.
    period: PeriodId = "18m"
    periods: List[ClassicRulePeriod] = []
    # When the stored history is too short for the period's start: says the
    # start moved and why. The dates below are the ones tested.
    note: Optional[str] = None
    # "5 published rules on NVDA, Jun 24, 2025 to Dec 24, 2026: 2 ended above holding, 2 below,
    # 1 had no trade in this period."
    count_line: Optional[str] = None
    first_date: Optional[date] = None
    last_date: Optional[date] = None
    starting_value: float = 10000.0
    transaction_cost_bps: Optional[float] = None
    slippage_bps: Optional[float] = None
    rows: List[ClassicRuleRow] = []
    computed_at: Optional[datetime] = None
