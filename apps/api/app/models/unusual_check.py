"""Slice L2: what was unusual about a stock at one session's close.

One row per (symbol, session): the filings route's response and the
signal-scan route's response as they were computed for that session, so
Today's mark and Ask's two cards are drawn from the row without calling the
two routes again. Nothing in a row depends on a user.

Written by the nightly job (`origin="nightly"`) and, for a stock nobody
follows, by `POST /api/unusual-today` when first asked (`origin="on_demand"`).
UNIQUE (symbol, session_date): the scheduler runs in every process with no
leader lock, so two runs can compute the same symbol; the write is an upsert
that replaces a row only while it is incomplete (see
`services/unusual_today.write`).
"""
from __future__ import annotations

from datetime import date, datetime
from typing import Optional

from sqlalchemy import JSON, Boolean, Date, DateTime, Integer, String, UniqueConstraint
from sqlalchemy.orm import Mapped, mapped_column

from app.db.session import Base


class UnusualCheck(Base):
    __tablename__ = "unusual_checks"
    __table_args__ = (UniqueConstraint("symbol", "session_date", name="uq_unusual_check"),)

    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    symbol: Mapped[str] = mapped_column(String(16), nullable=False, index=True)
    # The last completed session the row is for (New York close).
    session_date: Mapped[date] = mapped_column(Date, nullable=False, index=True)
    origin: Mapped[str] = mapped_column(String(16), nullable=False)        # nightly | on_demand
    # False while something may still change for this session: the scan ran on
    # a bar older than the session, or the SEC did not answer. An incomplete
    # row is replaced by the next computation; a complete one never is.
    complete: Mapped[bool] = mapped_column(Boolean, nullable=False, default=False)
    # The filings route's response, or null with the reason in finding_note.
    finding: Mapped[Optional[dict]] = mapped_column(JSON, nullable=True)
    finding_note: Mapped[Optional[str]] = mapped_column(String(255), nullable=True)
    # True: a lead; False: "nothing unusual"; null: no filings answer.
    finding_unusual: Mapped[Optional[bool]] = mapped_column(Boolean, nullable=True)
    # The signal-scan route's response (any status).
    scan: Mapped[Optional[dict]] = mapped_column(JSON, nullable=True)
    # True: one or more unusual readings; False: nothing unusual; null: the
    # scan could not run (too little stored history, no prices).
    scan_unusual: Mapped[Optional[bool]] = mapped_column(Boolean, nullable=True)
    scan_as_of: Mapped[Optional[date]] = mapped_column(Date, nullable=True)
    # Naive UTC, as the other job tables store it.
    computed_at: Mapped[datetime] = mapped_column(DateTime, default=datetime.utcnow, nullable=False)
