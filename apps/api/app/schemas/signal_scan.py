"""Response for GET /api/company/{symbol}/signal-scan (Slice K4)."""
from __future__ import annotations

from datetime import date
from typing import Optional

from pydantic import BaseModel


class SignalScanRun(BaseModel):
    """One earlier run on the same side of the median, at or beyond this value, and what the price did after it."""
    start: date
    close: float
    change_20: Optional[float] = None        # adjusted close 20 sessions later, as a fraction
    change_60: Optional[float] = None


class SignalScanFollowed(BaseModel):
    days: int                                 # days whose 20-session-later close is known
    median_20: Optional[float] = None
    median_60: Optional[float] = None
    share_higher_20: Optional[float] = None
    share_higher_60: Optional[float] = None


class SignalScanReading(BaseModel):
    key: str
    label: str
    value: float
    as_of: date
    side: str                                 # "high" | "low": the side of its own median
    share_of_days: float                      # at or beyond this, on its side of its own median
    days: int                                 # days in the history used
    earlier_runs: int                         # separate earlier runs (split after 10 quiet sessions)
    recent_runs: list[date]                   # their start dates, latest first (up to 5)
    record_value: float
    record_date: date
    history_start: date
    unusual: bool
    # Why this reading cannot count however rare it looks (at its limit, a
    # half-day session's volume), if so.
    ignored: Optional[str] = None
    runs: list[SignalScanRun] = []
    followed: Optional[SignalScanFollowed] = None
    baseline: Optional[SignalScanFollowed] = None
    # Fewer than 5 earlier runs: the phone must say there are too few
    # earlier cases to say anything.
    too_few_cases: bool = False
    too_few_note: Optional[str] = None
    sentence: str
    # trend | range | year | volume | strength. Only each family's rarest
    # unusual reading is an item; `also` names the family's other unusual
    # readings, which would say the same thing again.
    family: str = ""
    also: list[str] = []


class SignalScanValue(BaseModel):
    """One candidate as read today, unusual or not (Slice M1)."""
    key: str
    label: str
    value: float
    side: str                                 # high | low, against its own median
    share_of_days: float                      # of days at least this extreme, on that side
    days: int
    ignored: Optional[str] = None
    sentence: str


class SignalScanResponse(BaseModel):
    symbol: str
    status: str                               # "ok" | "too_little_history" | "no_data"
    as_of: Optional[date] = None              # the last stored bar used
    first_bar: Optional[date] = None
    items: list[SignalScanReading] = []       # unusual today, rarest first (up to 3)
    always: list[SignalScanReading] = []      # distance from the 200- and 50-day averages
    nothing_unusual: Optional[str] = None
    last_unusual: Optional[date] = None       # within the past 30 sessions
    message: Optional[str] = None
    thresholds: dict[str, float]
    # Every candidate read today, in the scan's order (Slice M1).
    every: list[SignalScanValue] = []
