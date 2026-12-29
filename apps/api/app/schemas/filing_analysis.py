"""Response shapes for GET /api/company/{symbol}/filings."""
from __future__ import annotations

from typing import Optional

from pydantic import BaseModel, Field


class FilingQuarter(BaseModel):
    """One fiscal quarter, and the filing it was reported in."""
    label: str                              # "Q2 FY2027"
    period_end: str                         # ISO date
    fiscal_year: Optional[int] = None
    fiscal_period: Optional[str] = None     # Q1 … Q4
    form: Optional[str] = None              # 10-Q | 10-K
    filed: Optional[str] = None             # ISO date the filing reached the SEC
    filing_url: Optional[str] = None
    # Days the quarter ran (a 13- or 14-week quarter): flow figures are not
    # compared across quarters of different lengths (Slice M1 reads it).
    days: Optional[int] = None
    # Reported and derived figures by key (see `FilingMetric.key`, plus the
    # raw statement lines). A key is absent when the company does not report it.
    values: dict[str, float] = Field(default_factory=dict)


class FilingMetric(BaseModel):
    """One figure, with how it has moved.

    The series itself is `quarters[i].values[key]` — one place for every
    number, and a quarter with no figure simply lacks the key, so no client
    has to decode a list with holes in it."""
    key: str
    label: str
    group: str                              # Growth | Profitability | Cash | Balance sheet | Shareholders
    unit: str                               # usd | per_share | shares | percent | ratio | days
    better: str                             # up | down | none
    latest: Optional[float] = None
    change_qoq: Optional[float] = None
    change_yoy: Optional[float] = None
    change_kind: str                        # relative | points | absolute
    note: Optional[str] = None


class FilingFinding(BaseModel):
    """Something in the latest quarter that moved enough to state."""
    severity: str                           # watch | good | info
    category: str                           # growth | margins | cash | balance_sheet | shareholders
    title: str
    detail: str
    metrics: list[str] = Field(default_factory=list)


class FilingUnusual(BaseModel):
    """A figure in the latest quarter far from the company's own last eight.

    Ranked by how far it moved from the same quarter a year earlier, plus how
    far outside its prior range it sits, measured in that range (see
    `filing_financials.rank_unusual`). Facts and dates only."""
    key: str                                # metric key, e.g. net_cash, capital_expenditure_share
    label: str
    unit: str                               # usd | percent | days | ratio | shares
    value: float
    compared_with: str                      # "the same quarter a year earlier"
    compared_value: float
    compared_period_end: str                # ISO date
    gap: str                                # "up 17.7 points from a year earlier"
    score: float
    extreme: Optional[str] = None           # highest | lowest of the quarters shown
    event: bool = False                     # a one-quarter event, said with its size
    quarter_label: str
    period_end: str                         # ISO date
    form: Optional[str] = None
    filed: Optional[str] = None
    filing_url: Optional[str] = None
    sentence: str


class FilingRelease(BaseModel):
    """The company's own earnings release for the latest quarter (K5a): the
    8-K with Item 2.02 and its Exhibit 99.1. Offered to open and read; no
    figure is taken out of it."""
    filed: str                              # ISO date the 8-K reached the SEC
    url: str                                # Exhibit 99.1 on sec.gov, or the filing's index
    exhibit_found: bool                     # False: `url` is the filing; the exhibit was not identified
    accession: str
    report_form: Optional[str] = None       # the 10-Q or 10-K it came before
    report_filed: Optional[str] = None
    days_before_report: Optional[int] = None   # 0 = the same day as the report


class FilingAnalysisResponse(BaseModel):
    symbol: str
    company_name: str
    cik: str
    source: str = "SEC EDGAR XBRL company facts (10-Q and 10-K filings)"
    latest: FilingQuarter
    quarters: list[FilingQuarter]           # oldest first; the last one is `latest`
    metrics: list[FilingMetric]
    findings: list[FilingFinding]
    # The one fact furthest from the company's own history, and up to two
    # more. When nothing is, `lead` is null and `nothing_unusual` says so.
    lead: Optional[FilingUnusual] = None
    also_unusual: list[FilingUnusual] = Field(default_factory=list)
    nothing_unusual: Optional[str] = None
    # K5a: the latest quarter's earnings release, or null with the reason.
    release: Optional[FilingRelease] = None
    release_unavailable: Optional[str] = None
    computed_at: str
