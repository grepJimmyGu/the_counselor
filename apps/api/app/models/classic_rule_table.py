"""Slice L5: a stock's classic-rules table, kept for one session.

Computed when a signed-in user first asks for the stock after a close, and
kept until the next close: one row per (symbol, session), holding the whole
answer. Older rows for the stock are deleted when a new one is written.
Never computed for the market. UNIQUE (symbol, session_date): two requests
computing the same table at once store one (insert, or nothing).
"""
from __future__ import annotations

from datetime import date, datetime

from sqlalchemy import JSON, Date, DateTime, Integer, String, UniqueConstraint
from sqlalchemy.orm import Mapped, mapped_column

from app.db.session import Base


class ClassicRuleTable(Base):
    __tablename__ = "classic_rule_tables"
    __table_args__ = (UniqueConstraint("symbol", "session_date", name="uq_classic_rule_table"),)

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    symbol: Mapped[str] = mapped_column(String(16), nullable=False, index=True)
    session_date: Mapped[date] = mapped_column(Date, nullable=False)
    # Which rule list produced it (CLASSIC_RULES ids, in order).
    rules_version: Mapped[str] = mapped_column(String(255), nullable=False)
    table: Mapped[dict] = mapped_column(JSON, nullable=False)
    computed_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.utcnow, nullable=False)
