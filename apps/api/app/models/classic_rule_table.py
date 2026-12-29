"""Slice L5: a stock's classic-rules table, kept for one session.

Computed when a signed-in user first asks for the stock after a close, and
kept until the next close: one row per (symbol, session, period), holding the
whole answer. `period` came with Slice M2a; rows stored before it are ten-year
tables (the migration gives them '10y'). Older rows for the stock are deleted when a new one is written.
Never computed for the market. UNIQUE (symbol, session_date, period): two requests
computing the same table at once store one (insert, or nothing).
"""
from __future__ import annotations

from datetime import date, datetime

from sqlalchemy import JSON, Date, DateTime, Integer, String, UniqueConstraint
from sqlalchemy.orm import Mapped, mapped_column

from app.db.session import Base


class ClassicRuleTable(Base):
    __tablename__ = "classic_rule_tables"
    __table_args__ = (UniqueConstraint("symbol", "session_date", "period", name="uq_classic_rule_table_period"),)

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    symbol: Mapped[str] = mapped_column(String(16), nullable=False, index=True)
    session_date: Mapped[date] = mapped_column(Date, nullable=False)
    # 6m | 1y | 18m | 3y | 5y | 10y (services/classic_rules.PERIODS).
    period: Mapped[str] = mapped_column(String(8), nullable=False, default="10y", server_default="10y")
    # Which rule list produced it (CLASSIC_RULES ids, in order).
    rules_version: Mapped[str] = mapped_column(String(255), nullable=False)
    table: Mapped[dict] = mapped_column(JSON, nullable=False)
    computed_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.utcnow, nullable=False)
