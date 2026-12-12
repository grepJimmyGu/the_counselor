"""A trade a user considered and kept (revamp B1).

Saved from the trade screen with "Watch" or "Trade now → I placed it", and
the record the monitor (B2) reminds from. Livermore never places the order:
the user enters it at their broker, records it here, and closes it here.

`user_id` is deliberately not a foreign key to users.id (apps/api/CLAUDE.md,
trap 1). Datetimes are naive UTC, as `option_plans` stores them.
"""
from __future__ import annotations

from datetime import datetime
from typing import Optional

from sqlalchemy import JSON, DateTime, Float, Integer, String
from sqlalchemy.ext.mutable import MutableDict
from sqlalchemy.orm import Mapped, mapped_column

from app.db.session import Base


class TradePlan(Base):
    __tablename__ = "trade_plans"

    id: Mapped[str] = mapped_column(String(36), primary_key=True)
    user_id: Mapped[str] = mapped_column(String(36), nullable=False, index=True)
    symbol: Mapped[str] = mapped_column(String(20), nullable=False)
    # shares | call | put. A put is how a fall is traded; there is no shorting.
    instrument: Mapped[str] = mapped_column(String(8), nullable=False)
    entry: Mapped[float] = mapped_column(Float, nullable=False)
    give_up: Mapped[float] = mapped_column(Float, nullable=False)
    target: Mapped[float] = mapped_column(Float, nullable=False)
    # Share of the account at risk, 0.1–5. Null when saved with nothing to
    # size against.
    risk_percent: Mapped[Optional[float]] = mapped_column(Float, nullable=True)
    # The shares or contracts the screen showed (or the user recorded as
    # placed). Null when unsized. The account value itself is not stored.
    quantity: Mapped[Optional[int]] = mapped_column(Integer, nullable=True)
    # short | long: which weighted signals the monitor reads (R23).
    horizon: Mapped[str] = mapped_column(String(8), nullable=False)
    # For a call or put: {kind, strike, premium, expiration, contract_id,
    # is_estimate}. Null for shares.
    option: Mapped[Optional[dict]] = mapped_column(JSON, nullable=True)
    # The price the user saw when saving.
    price_at_save: Mapped[float] = mapped_column(Float, nullable=False)
    # Where the trade came from (revamp H3): considered (from the trade
    # screen) | holding (two prices set on shares already held at the
    # broker). Null on rows made before H3; read as considered. For a
    # holding, `entry` is the price when the two prices were set (it moves
    # with them) and `entered_price` is the broker's average cost or null:
    # never a planned entry (R66, R67).
    origin: Mapped[Optional[str]] = mapped_column(String(16), nullable=True)
    # watching | in_trade | closed. Closed is final.
    state: Mapped[str] = mapped_column(String(16), nullable=False, index=True)
    entered_price: Mapped[Optional[float]] = mapped_column(Float, nullable=True)
    entered_at: Mapped[Optional[datetime]] = mapped_column(DateTime, nullable=True)
    closed_at: Mapped[Optional[datetime]] = mapped_column(DateTime, nullable=True)
    # target | give_up | other. Always the user's: the monitor reminds, it
    # never closes a trade.
    closed_reason: Mapped[Optional[str]] = mapped_column(String(16), nullable=True)
    closed_price: Mapped[Optional[float]] = mapped_column(Float, nullable=True)
    # Reminders already sent, for B2's "fires once": {"entry": iso, ...}.
    # MutableDict so an in-place change is seen and saved.
    fired: Mapped[dict] = mapped_column(MutableDict.as_mutable(JSON), nullable=False, default=dict)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.utcnow, nullable=False, index=True)
    updated_at: Mapped[datetime] = mapped_column(
        DateTime, default=datetime.utcnow, onupdate=datetime.utcnow, nullable=False
    )
