"""Paper trading bots (Slice K3a): a rule run on one stock with made-up money.

A signed-in user deploys one of four simple rules on one US stock. A job
judges it once per trading session after the close, on that session's bar,
and keeps the bot's own account here. No order is ever placed anywhere.

Three tables, all new (real positions a user declares live in
`position_states`, and nothing simulated is ever written there):

- `paper_bots`: the bot and its rule (a StrategyJSON the engine accepts).
- `paper_bot_days`: one row per judged session; the account after that
  session's close. UNIQUE (bot_id, session_date): two processes judging the
  same session at once (the scheduler runs in every process, and two run
  during a deploy) cannot both write it.
- `paper_bot_fills`: one row per simulated trade, at most one per session.

`user_id` is not a foreign key to users.id (apps/api/CLAUDE.md, trap 1).
Datetimes are naive UTC, as `trade_plans` stores them.
"""
from __future__ import annotations

from datetime import date, datetime
from typing import Optional

from sqlalchemy import JSON, Date, DateTime, Float, ForeignKey, Integer, String, UniqueConstraint
from sqlalchemy.orm import Mapped, mapped_column

from app.db.session import Base


class PaperBot(Base):
    __tablename__ = "paper_bots"

    id: Mapped[str] = mapped_column(String(36), primary_key=True)
    user_id: Mapped[str] = mapped_column(String(36), nullable=False, index=True)
    symbol: Mapped[str] = mapped_column(String(16), nullable=False)
    # The StrategyJSON the engine runs, validated at deploy. Its start_date is
    # `first_session`; its end_date is moved to each judged session.
    rule: Mapped[dict] = mapped_column(JSON, nullable=False)
    starting_cash: Mapped[float] = mapped_column(Float, nullable=False)
    # running | paused | stopped. Paused: the stock has had no bars for a
    # while (`reason` says so). Stopped: by its owner; the ledger is kept.
    status: Mapped[str] = mapped_column(String(16), nullable=False, index=True)
    reason: Mapped[Optional[str]] = mapped_column(String(255), nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.utcnow, nullable=False)
    # The first session whose close is judged: the session in progress when
    # deployed during or before one, otherwise the next.
    first_session: Mapped[date] = mapped_column(Date, nullable=False)
    last_judged_session: Mapped[Optional[date]] = mapped_column(Date, nullable=True)
    stopped_at: Mapped[Optional[datetime]] = mapped_column(DateTime, nullable=True)
    # Fills recorded after this are "unseen" until the owner opens the bot.
    fills_seen_at: Mapped[Optional[datetime]] = mapped_column(DateTime, nullable=True)


class PaperBotDay(Base):
    __tablename__ = "paper_bot_days"
    __table_args__ = (UniqueConstraint("bot_id", "session_date", name="uq_paper_bot_day"),)

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    bot_id: Mapped[str] = mapped_column(String(36), ForeignKey("paper_bots.id", ondelete="CASCADE"),
                                        nullable=False, index=True)
    session_date: Mapped[date] = mapped_column(Date, nullable=False)
    desired: Mapped[str] = mapped_column(String(8), nullable=False)        # in | out
    shares: Mapped[float] = mapped_column(Float, nullable=False)
    cash: Mapped[float] = mapped_column(Float, nullable=False)
    close: Mapped[float] = mapped_column(Float, nullable=False)            # raw close of the session
    value: Mapped[float] = mapped_column(Float, nullable=False)            # cash + shares * close
    # The same starting cash put into the stock at the first judged close and
    # left there; splits and dividends handled as for the bot. Its shares and
    # cash are kept so the next session can carry them forward.
    held_value: Mapped[float] = mapped_column(Float, nullable=False)
    held_shares: Mapped[float] = mapped_column(Float, nullable=False)
    held_cash: Mapped[float] = mapped_column(Float, nullable=False)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.utcnow, nullable=False)


class PaperBotFill(Base):
    __tablename__ = "paper_bot_fills"
    __table_args__ = (UniqueConstraint("bot_id", "session_date", name="uq_paper_bot_fill"),)

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    bot_id: Mapped[str] = mapped_column(String(36), ForeignKey("paper_bots.id", ondelete="CASCADE"),
                                        nullable=False, index=True)
    session_date: Mapped[date] = mapped_column(Date, nullable=False)
    side: Mapped[str] = mapped_column(String(4), nullable=False)           # buy | sell
    shares: Mapped[float] = mapped_column(Float, nullable=False)
    price: Mapped[float] = mapped_column(Float, nullable=False)            # raw close of the session
    cost: Mapped[float] = mapped_column(Float, nullable=False)
    cash_after: Mapped[float] = mapped_column(Float, nullable=False)
    shares_after: Mapped[float] = mapped_column(Float, nullable=False)
    # The next session's raw open, once known: what an order placed after
    # the close would have got. The ledger itself uses `price`.
    next_open: Mapped[Optional[float]] = mapped_column(Float, nullable=True)
    created_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.utcnow, nullable=False)
