"""Stored trades (revamp B1): what the app sends and gets back.

The price-order rule is the app's (`TradeIdea.problem`): for shares or a
call the give-up price is below the entry and the target above it; for a put
the other way round.
"""
from __future__ import annotations

from datetime import datetime
from typing import Dict, List, Literal, Optional

from pydantic import BaseModel, Field, field_validator, model_validator

from app.schemas.options import SYMBOL

Instrument = Literal["shares", "call", "put"]
Horizon = Literal["short", "long"]
TradeState = Literal["watching", "in_trade", "closed"]
CloseReason = Literal["target", "give_up", "other"]
# considered: from the trade screen. holding: two prices set on shares the
# user already holds at the broker (H3).
Origin = Literal["considered", "holding"]

_PRICE = dict(gt=0, le=1_000_000)


def order_problem(instrument: str, entry: float, give_up: float, target: float) -> Optional[str]:
    """What is wrong with the three prices' order, or None."""
    if instrument == "put":
        if give_up > entry > target:
            return None
        return "For a put, the give-up price must be above the entry and the target below it."
    if give_up < entry < target:
        return None
    return "For a rise, the give-up price must be below the entry and the target above it."


class TradeOption(BaseModel):
    kind: Literal["call", "put"]
    strike: float = Field(**_PRICE)
    # Per share.
    premium: float = Field(**_PRICE)
    expiration: str = Field(min_length=10, max_length=10)  # "2027-01-15"
    contract_id: str = Field(min_length=1, max_length=64)
    is_estimate: bool = False


class TradePlanCreate(BaseModel):
    symbol: str
    instrument: Instrument
    entry: float = Field(**_PRICE)
    give_up: float = Field(**_PRICE)
    target: float = Field(**_PRICE)
    risk_percent: Optional[float] = Field(default=None, ge=0.1, le=5)
    quantity: Optional[int] = Field(default=None, ge=1, le=10_000_000)
    horizon: Horizon
    option: Optional[TradeOption] = None
    price_at_save: float = Field(**_PRICE)
    # "Watch" saves it watching; "Trade now → I placed it" saves it in_trade.
    state: Literal["watching", "in_trade"] = "watching"
    entered_price: Optional[float] = Field(default=None, **_PRICE)
    # H3: "holding" for shares already held. Then `entry` and
    # `price_at_save` are both the price now, `entered_price` is the
    # broker's average cost or null, and the order rule is judged against
    # the price now, so a give-up above the cost is allowed (R67).
    origin: Origin = "considered"

    @field_validator("symbol")
    @classmethod
    def _a_ticker(cls, value: str) -> str:
        symbol = value.strip().upper()
        if not SYMBOL.match(symbol):
            raise ValueError("Not a ticker symbol.")
        return symbol

    @model_validator(mode="after")
    def _consistent(self) -> "TradePlanCreate":
        problem = order_problem(self.instrument, self.entry, self.give_up, self.target)
        if problem:
            raise ValueError(problem)
        if self.instrument == "shares" and self.option is not None:
            raise ValueError("A share trade has no option contract.")
        if self.instrument != "shares":
            if self.option is None:
                raise ValueError("A call or put needs its option contract.")
            if self.option.kind != self.instrument:
                raise ValueError("The option contract's kind must match the instrument.")
        if self.origin == "holding":
            if self.instrument != "shares":
                raise ValueError("A holding is kept for shares only.")
            if self.state != "in_trade":
                raise ValueError("A holding is kept as a trade in progress.")
            if abs(self.entry - self.price_at_save) > 0.005:
                raise ValueError("For a holding, the price the prices are set against is the price now.")
            return self
        if self.state == "in_trade" and self.entered_price is None:
            raise ValueError("A trade recorded as placed needs the price it was entered at.")
        if self.state == "watching" and self.entered_price is not None:
            raise ValueError("A watched trade has no entry yet.")
        return self


class TradePlanUpdate(BaseModel):
    """Move a price. Give-up and target while watching or in a trade; the
    entry only while watching. Omitted fields stay as they are."""
    entry: Optional[float] = Field(default=None, **_PRICE)
    give_up: Optional[float] = Field(default=None, **_PRICE)
    target: Optional[float] = Field(default=None, **_PRICE)
    # H3, a holding only: the price now, which the moved prices are judged
    # against (R67) and which becomes its `entry`. Refused for a considered
    # trade.
    price_now: Optional[float] = Field(default=None, **_PRICE)

    @model_validator(mode="after")
    def _something(self) -> "TradePlanUpdate":
        if self.entry is None and self.give_up is None and self.target is None:
            raise ValueError("Send a price to change.")
        return self


class TradeEntered(BaseModel):
    """"I placed it": the price it was entered at, and the size if it differs
    from what the screen showed."""
    price: float = Field(**_PRICE)
    quantity: Optional[int] = Field(default=None, ge=1, le=10_000_000)


class TradeClose(BaseModel):
    reason: CloseReason
    price: Optional[float] = Field(default=None, **_PRICE)


class FiredReminder(BaseModel):
    """One reminder that has gone out (B2). Both times are UTC."""
    # When the price was reached: the start of the 5-minute bar that reached it.
    at: datetime
    # When the monitor found it and sent the reminder.
    sent: datetime


class TradeReminderNotice(BaseModel):
    """A reminder as the user received it in the app. `id` is the notice's,
    for marking it read through the existing notices routes."""
    id: int
    title: str
    body: str
    created_at: datetime
    read: bool


class ReminderStatus(BaseModel):
    """Whether trade reminders are being sent, and on what terms (B4a). The
    app says only this; it never promises a reminder the server is not
    sending. Built from the monitor's own settings and constants."""
    # TRADE_MONITOR_ENABLED.
    sending: bool
    # "9:30 am–4:00 pm ET, weekdays": the session whose prices are read.
    hours: str
    opens: str        # "09:30", New York time
    closes: str       # "16:00", New York time
    time_zone: str    # "America/New_York"
    # How far behind the prices are.
    delay_minutes: int
    channels: List[str]


class TradePlanView(BaseModel):
    id: str
    symbol: str
    instrument: Instrument
    entry: float
    give_up: float
    target: float
    risk_percent: Optional[float] = None
    quantity: Optional[int] = None
    horizon: Horizon
    option: Optional[TradeOption] = None
    price_at_save: float
    state: TradeState
    # For a holding (H3): the broker's average cost, or null.
    entered_price: Optional[float] = None
    entered_at: Optional[datetime] = None
    # considered | holding. Rows from before H3 read as considered. For a
    # holding, `entry` is the price when the two prices were last set, not an
    # entry (R66).
    origin: Origin = "considered"
    closed_at: Optional[datetime] = None
    closed_reason: Optional[CloseReason] = None
    closed_price: Optional[float] = None
    # Which reminders have gone out, keyed entry | give_up | target (B2).
    fired: Dict[str, FiredReminder] = {}
    # The reminders sent for this trade, newest first (B2).
    reminders: List[TradeReminderNotice] = []
    created_at: datetime
    updated_at: datetime
