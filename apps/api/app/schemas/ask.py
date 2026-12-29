"""Ask (revamp D1): the request, the answer, and the status the app reads first."""
from __future__ import annotations

from datetime import date, datetime
from typing import List, Literal, Optional, Union

from pydantic import BaseModel, Field

AskStatus = Literal[
    "answered", "nothing_found", "no_model", "turned_off", "daily_cap", "busy", "provider_failed", "rejected",
]


class AskRequest(BaseModel):
    question: str = Field(..., min_length=1, max_length=500)
    # The company page the question was asked from, if any.
    symbol: Optional[str] = Field(default=None, max_length=12)


class UsedItem(BaseModel):
    """One thing the answer was given and used, dated."""
    id: str
    kind: Literal["news", "move", "closes", "sector", "finding", "scan", "figures", "indicators"]
    label: str
    source: Optional[str] = None
    date: Optional[str] = None
    url: Optional[str] = None
    # The answer's picture is drawn from this item.
    shown_as_picture: bool = False


class ClosePoint(BaseModel):
    date: date
    close: float


class ClosesPicture(BaseModel):
    kind: Literal["closes"] = "closes"
    symbol: str
    # Adjusted daily closes, oldest first.
    points: List[ClosePoint]


class FlowWeek(BaseModel):
    week_ending: date
    cmf: Optional[float] = None


class SectorFlowPicture(BaseModel):
    kind: Literal["sector_flow"] = "sector_flow"
    etf: str
    weeks: List[FlowWeek]
    return_5d: Optional[float] = None


class AskAnswer(BaseModel):
    status: AskStatus
    # A plain sentence for every status but "answered".
    message: Optional[str] = None
    # One sentence of at most 20 words that answers the question (Slice M1),
    # under the same number check as the paragraph. Shown first; the
    # paragraph (at most 70 words) is the detail.
    headline: Optional[str] = None
    paragraph: Optional[str] = None
    symbol: Optional[str] = None
    other_symbols: List[str] = []
    sector: Optional[str] = None
    used: List[UsedItem] = []
    # What was looked at to answer, in plain words, used or not (Slice L0).
    # Said with "nothing_found" too, so the reply is never a bare "nothing".
    looked_at: List[str] = []
    picture: Optional[Union[ClosesPicture, SectorFlowPicture]] = None
    questions_left: Optional[int] = None
    resets_at: Optional[datetime] = None
    as_of: datetime


class AskStatusView(BaseModel):
    enabled: bool
    model_configured: bool
    daily_cap: int
    questions_left: int
    # When the oldest question in the last 24 hours stops counting.
    resets_at: Optional[datetime] = None
    # Where a question is sent: the host of the model provider, nothing else.
    provider_host: Optional[str] = None
