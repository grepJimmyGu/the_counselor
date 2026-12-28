"""Slice L2: POST /api/unusual-today."""
from __future__ import annotations

from datetime import date, datetime
from typing import List, Literal, Optional

from pydantic import BaseModel, Field

from app.schemas.filing_analysis import FilingAnalysisResponse
from app.schemas.signal_scan import SignalScanResponse

MAX_SYMBOLS = 60


class UnusualTodayRequest(BaseModel):
    symbols: List[str] = Field(..., min_length=1, max_length=MAX_SYMBOLS)
    # True: each checked row carries the two route responses whole, for the
    # cards. False (Today's marks): the facts below only.
    detail: bool = False


class UnusualTodayRow(BaseModel):
    symbol: str
    # checked: a stored row (from the nightly job, or computed now).
    # not_checked: no row yet. `message` says when it will be.
    status: Literal["checked", "not_checked"]
    message: Optional[str] = None
    # The session the row is for; it can be the session before the latest when
    # the evening's run has not reached this stock yet. The phone shows it.
    session_date: Optional[date] = None
    checked_at: Optional[datetime] = None
    unusual: bool = False
    # True: the latest filing has a lead; False: nothing unusual; null: no filings answer.
    finding_unusual: Optional[bool] = None
    finding_label: Optional[str] = None
    finding_note: Optional[str] = None
    # True: unusual readings today; False: nothing unusual; null: the scan could not run.
    scan_unusual: Optional[bool] = None
    scan_labels: List[str] = []
    scan_as_of: Optional[date] = None
    finding: Optional[FilingAnalysisResponse] = None
    scan: Optional[SignalScanResponse] = None


class UnusualTodayView(BaseModel):
    # The last completed session (New York close).
    session_date: date
    rows: List[UnusualTodayRow]
    checked: int
    unusual: int
