"""Quarterly financials, metric trends and flags from SEC 10-Q / 10-K data.

Input is the SEC's own XBRL "company facts" for one company: every number
the company tagged in a filing, with the period it covers, the form it came
from, and the date it was filed. Output is what a careful reader would pull
out of the latest quarterly report:

  - the last several quarters as one table (income, cash flow, balance sheet),
    each quarter linked to the filing it came from;
  - each key metric as a series, with its change from last quarter and from
    a year ago, and plain facts about it ("highest in 8 quarters");
  - findings: the specific things that moved enough to be worth a sentence.

EVERYTHING HERE IS ARITHMETIC ON REPORTED NUMBERS. Nothing is forecast, and
no finding says what a number will do next or what an investor should do.
A finding states what was reported and what it mechanically means (for
example, receivables growing faster than sales means a larger share of the
quarter's revenue has not been collected) — never why management let it
happen. Thresholds decide what is worth flagging; they are named constants
below so they can be argued with.

THREE THINGS ABOUT THE SOURCE THAT SHAPE THE CODE

1. Quarters are not all reported as quarters. Income statements give the
   three-month figure for Q1–Q3 but only the full year in the 10-K, and cash
   flow statements are year-to-date in every 10-Q. So a quarter is taken
   directly when the filing has it, and otherwise derived by subtracting the
   previous year-to-date figure with the same start date (Q4 = year − nine
   months).

2. Companies change tags. Revenue may be `Revenues` one year and
   `RevenueFromContractWithCustomerExcludingAssessedTax` the next. Each
   concept is a list of tags pooled together; when two filings report the
   same period, the most recently filed value wins — which is also what
   keeps per-share figures consistent across a stock split, because later
   filings restate their comparatives.

3. `fy` / `fp` on a fact describe the FILING, not the period: a comparative
   in the Q2 FY2027 10-Q carries fy=2027, fp=Q2 even though it is last
   year's number. A quarter is labelled from the earliest filing that
   reported that period end.
"""
from __future__ import annotations

from dataclasses import dataclass, field
from datetime import date, datetime
from typing import Optional

# ── What to read ─────────────────────────────────────────────────────────────

# Flows: reported over a period. Tags in order of preference: for each
# quarter the first tag that has a value is used, so a company that changes
# tag mid-history still gives one unbroken series, and two tags that mean
# slightly different things are never mixed within a quarter.
FLOW_TAGS: dict[str, list[str]] = {
    "revenue": [
        "RevenueFromContractWithCustomerExcludingAssessedTax", "Revenues", "SalesRevenueNet",
        "RevenueFromContractWithCustomerIncludingAssessedTax",
        "RevenuesNetOfInterestExpense",          # banks and brokers
    ],
    "cost_of_revenue": ["CostOfRevenue", "CostOfGoodsAndServicesSold", "CostOfGoodsSold"],
    "gross_profit": ["GrossProfit"],
    "research_and_development": ["ResearchAndDevelopmentExpense"],
    "selling_general_admin": ["SellingGeneralAndAdministrativeExpense"],
    "operating_income": ["OperatingIncomeLoss"],
    "net_income": ["NetIncomeLoss"],
    "eps_diluted": ["EarningsPerShareDiluted"],
    "diluted_shares": ["WeightedAverageNumberOfDilutedSharesOutstanding"],
    "operating_cash_flow": ["NetCashProvidedByUsedInOperatingActivities"],
    "capital_expenditure": ["PaymentsToAcquirePropertyPlantAndEquipment", "PaymentsToAcquireProductiveAssets"],
    "buybacks": ["PaymentsForRepurchaseOfCommonStock"],
    "dividends": ["PaymentsOfDividends", "PaymentsOfDividendsCommonStock"],
    "stock_compensation": ["ShareBasedCompensation"],
}

# Stocks: reported at a date.
INSTANT_TAGS: dict[str, list[str]] = {
    "cash": ["CashAndCashEquivalentsAtCarryingValue"],
    "short_term_investments": [
        "MarketableSecuritiesCurrent", "DebtSecuritiesCurrent",
        "AvailableForSaleSecuritiesDebtSecuritiesCurrent", "ShortTermInvestments",
    ],
    "long_term_investments": [
        "MarketableSecuritiesNoncurrent", "DebtSecuritiesNoncurrent",
        "AvailableForSaleSecuritiesDebtSecuritiesNoncurrent", "LongTermInvestments",
    ],
    "receivables": ["AccountsReceivableNetCurrent"],
    "inventory": ["InventoryNet"],
    "total_assets": ["Assets"],
    "total_liabilities": ["Liabilities"],
    # `LongTermDebt` is the whole of it, current portion included. Only when
    # a company does not tag that are the two halves added together.
    "term_debt": ["LongTermDebt", "LongTermDebtAndCapitalLeaseObligationsIncludingCurrentMaturities"],
    "term_debt_noncurrent": ["LongTermDebtNoncurrent", "LongTermDebtAndCapitalLeaseObligations"],
    "term_debt_current": ["LongTermDebtCurrent", "LongTermDebtAndCapitalLeaseObligationsCurrent"],
    "short_term_borrowings": ["CommercialPaper", "ShortTermBorrowings"],
    "equity": ["StockholdersEquity"],
    "deferred_revenue": ["ContractWithCustomerLiabilityCurrent", "DeferredRevenueCurrent"],
    "purchase_commitments": [
        "PurchaseObligation", "UnrecordedUnconditionalPurchaseObligationBalanceSheetAmount",
    ],
    # Remaining performance obligation: revenue under contract not yet
    # recognised (ASC 606). One tag for every company checked on 2026-12-27
    # (CRM, MSFT, ORCL, ADBE, NOW, SNOW, NVDA; AAPL and COST tag none). The
    # current portion is not here: company facts hold only undimensioned
    # facts, and every company checked tags that part on an axis.
    "remaining_performance_obligation": ["RevenueRemainingPerformanceObligation"],
}

# Averages and per-share figures cannot be subtracted to get a quarter:
# "year minus nine months" of a weighted share count is not a share count.
_NOT_ADDITIVE = {"diluted_shares"}

_PERIODIC_FORMS = {"10-Q", "10-K", "10-Q/A", "10-K/A"}
# A quarter is 12 to 17 weeks. Most filers' quarters are 13 weeks (90-92
# days), but a 52/53-week year can split as 12, 12, 12 and 16 or 17 weeks
# (Costco). The upper bound was 105 days, which dropped every such fourth
# quarter and left those companies with no quarters at all.
_QUARTER_DAYS = (75, 125)
# Two quarters are the same length within this many days (calendar quarters
# run 90 to 92). Beyond it, a flow figure such as revenue is not compared
# across them: a 16-week quarter has a third more selling days than a 12-week
# one, and its "growth" would be the calendar, not the business.
SAME_LENGTH_DAYS = 3
_MAX_CUMULATIVE_DAYS = 380
# A dropped investment line makes "cash and investments" unknown only if it
# was ever at least this share of the total.
INVESTMENT_PART_MATERIAL = 0.05
QUARTERS_RETURNED = 9          # the latest quarter, a year before it, and the run between
# A "latest quarter" older than this is not the latest: the company changed
# how it tags revenue, or stopped filing. Better no analysis than a stale one
# presented as current.
MAX_LATEST_AGE_DAYS = 200

# ── When something is worth a sentence ───────────────────────────────────────
GROWTH_SHIFT_POINTS = 0.05     # year-over-year growth moved by 5 points
MARGIN_SHIFT_POINTS = 0.01     # a margin moved by 1 point
RECEIVABLES_GAP_POINTS = 0.10  # receivables outgrew revenue by 10 points in the quarter
DAYS_SHIFT = 5.0               # days-sales-outstanding moved by 5 days
INVENTORY_DAYS_SHIFT = 10.0
CASH_CONVERSION_FLOOR = 0.80   # operating cash flow below 80% of net income
SHARE_COUNT_BUYBACK = -0.01    # diluted shares down 1% in a year
SHARE_COUNT_DILUTION = 0.02    # ... or up 2%
DEBT_JUMP = 0.20               # debt up 20% in the quarter
STOCK_COMP_HEAVY = 0.10        # stock compensation above 10% of revenue
CAPEX_JUMP = 0.50              # capital spending up 50% from a year ago


@dataclass
class Quarter:
    period_end: date
    label: str                       # "Q2 FY2027"
    fiscal_year: Optional[int]
    fiscal_period: Optional[str]     # "Q1" … "Q4"
    form: Optional[str]              # "10-Q" | "10-K"
    filed: Optional[date]
    filing_url: Optional[str]
    days: int = 91
    values: dict[str, Optional[float]] = field(default_factory=dict)

    def get(self, key: str) -> Optional[float]:
        return self.values.get(key)


@dataclass
class MetricTrend:
    key: str
    label: str
    group: str
    unit: str            # usd | per_share | shares | percent | ratio | days
    better: str          # up | down | none — which direction is the good one
    values: list[Optional[float]]    # one per quarter, oldest first
    latest: Optional[float]
    change_qoq: Optional[float]      # relative for money/shares, points or days otherwise
    change_yoy: Optional[float]
    change_kind: str     # relative | points | absolute
    note: Optional[str]  # a fact about the run: a streak, a high, a low


@dataclass
class Finding:
    severity: str        # good | watch | info
    category: str        # growth | margins | cash | balance_sheet | shareholders
    title: str
    detail: str
    metrics: list[str]


@dataclass
class UnusualFact:
    """One figure in the latest quarter, against the same quarter a year before."""
    key: str
    label: str
    unit: str                        # usd | percent | days | ratio | shares
    value: float
    compared_with: str               # "the same quarter a year earlier"
    compared_value: float
    compared_period_end: date
    gap: str                         # "up 17.7 points from a year earlier"
    score: float
    extreme: Optional[str]           # "highest" | "lowest" of the quarters shown, when true
    event: bool                      # a one-quarter event (a buyback, new debt), said with its size
    quarter_label: str
    period_end: date
    form: Optional[str]
    filed: Optional[date]
    filing_url: Optional[str]
    sentence: str


@dataclass
class EarningsRelease:
    """The company's own earnings release for the latest quarter: the 8-K
    with Item 2.02 and its Exhibit 99.1, found in the SEC's filing index.
    Offered to open and read; nothing is read out of it."""
    filed: date
    accession: str
    url: str                         # Exhibit 99.1, or the filing's index when the exhibit was not identified
    exhibit_found: bool
    report_form: Optional[str]       # the 10-Q or 10-K it came before
    report_filed: Optional[date]
    days_before_report: Optional[int]


@dataclass
class FilingAnalysis:
    symbol: str
    company_name: str
    cik: str
    quarters: list[Quarter]          # oldest first
    metrics: list[MetricTrend]
    findings: list[Finding]
    lead: Optional[UnusualFact] = None
    also_unusual: list[UnusualFact] = field(default_factory=list)
    nothing_unusual: Optional[str] = None
    release: Optional[EarningsRelease] = None
    release_unavailable: Optional[str] = None


# ── Reading the facts ────────────────────────────────────────────────────────

def _day(text: Optional[str]) -> Optional[date]:
    if not text:
        return None
    try:
        return datetime.strptime(text[:10], "%Y-%m-%d").date()
    except ValueError:
        return None


def _pool(us_gaap: dict, tags: list[str]) -> list[dict]:
    """Every fact for a concept, across its tags, in whichever unit it uses."""
    facts: list[dict] = []
    for tag in tags:
        for rows in (us_gaap.get(tag) or {}).get("units", {}).values():
            facts.extend(rows)
    return facts


def _latest_by_period(facts: list[dict]) -> dict[tuple[Optional[date], date], dict]:
    """One fact per (start, end): the most recently filed."""
    best: dict[tuple[Optional[date], date], dict] = {}
    for fact in facts:
        end = _day(fact.get("end"))
        if end is None or fact.get("val") is None:
            continue
        key = (_day(fact.get("start")), end)
        kept = best.get(key)
        if kept is None or (fact.get("filed") or "") >= (kept.get("filed") or ""):
            best[key] = fact
    return best


def quarterly_values(facts: list[dict], derive: bool = True) -> dict[date, float]:
    """Three-month values by period end, reported or derived (see module doc).

    With `derive=False` only figures the filing states for the quarter are
    returned — for concepts that cannot be subtracted."""
    periods = _latest_by_period(facts)
    spans = {key: float(fact["val"]) for key, fact in periods.items() if key[0] is not None}
    result: dict[date, float] = {}

    for (start, end), value in spans.items():
        if _QUARTER_DAYS[0] <= (end - start).days <= _QUARTER_DAYS[1]:
            result[end] = value

    if not derive:
        # An average over the year is close to the day-weighted mean of the
        # four quarterly averages, so the quarter the 10-K leaves out is the
        # year's figure times its days, less the other three times theirs,
        # over its own days. (With four equal quarters this is four times the
        # year less the other three; weighting matters for a 16-week fourth.)
        # Periods are inclusive of both dates: a 13-week quarter is 91 days.
        lengths = {
            end: (end - start).days + 1 for (start, end) in spans
            if _QUARTER_DAYS[0] <= (end - start).days <= _QUARTER_DAYS[1]
        }
        for (start, end), value in spans.items():
            if end in result or not 350 <= (end - start).days <= _MAX_CUMULATIVE_DAYS:
                continue
            others = sorted(other for other in result if start < other < end)
            if len(others) == 3:
                own_days = (end - others[-1]).days
                weighted = sum(result[other] * lengths.get(other, 91) for other in others)
                result[end] = (value * ((end - start).days + 1) - weighted) / own_days
        return result

    # Year-to-date and full-year figures: subtract the previous year-to-date
    # figure that starts on the same day and ends one quarter earlier.
    cumulative = sorted(
        (key for key in spans if _QUARTER_DAYS[1] < (key[1] - key[0]).days <= _MAX_CUMULATIVE_DAYS),
        key=lambda key: (key[1], (key[1] - key[0]).days),
    )
    for start, end in cumulative:
        if end in result:
            continue
        previous = [
            other for other in spans
            if other[0] == start and _QUARTER_DAYS[0] <= (end - other[1]).days <= _QUARTER_DAYS[1]
        ]
        if previous:
            result[end] = spans[(start, end)] - spans[max(previous, key=lambda key: key[1])]
    return result


def instant_values(facts: list[dict]) -> dict[date, float]:
    return {end: float(fact["val"]) for (start, end), fact in _latest_by_period(facts).items()}


def _by_priority(us_gaap: dict, tags: list[str], reader) -> dict[date, float]:
    """One series from several tags: per date, the first tag that has a value."""
    merged: dict[date, float] = {}
    for tag in tags:
        for end, value in reader(_pool(us_gaap, [tag])).items():
            merged.setdefault(end, value)
    return merged


def _period_identity(facts: list[dict], end: date) -> Optional[dict]:
    """The earliest periodic filing that reported this period end."""
    candidates = [
        fact for fact in facts
        if _day(fact.get("end")) == end and fact.get("form") in _PERIODIC_FORMS and fact.get("filed")
    ]
    return min(candidates, key=lambda fact: fact["filed"]) if candidates else None


def _filing_url(cik: str, accession: Optional[str]) -> Optional[str]:
    if not accession:
        return None
    return f"https://www.sec.gov/Archives/edgar/data/{int(cik)}/{accession.replace('-', '')}/{accession}-index.htm"


def build_quarters(company_facts: dict, cik: str) -> list[Quarter]:
    us_gaap = (company_facts.get("facts") or {}).get("us-gaap") or {}
    revenue_facts = _pool(us_gaap, FLOW_TAGS["revenue"])
    revenue = quarterly_values(revenue_facts)
    if not revenue:
        return []

    flows = {
        key: _by_priority(
            us_gaap, tags, lambda facts, key=key: quarterly_values(facts, derive=key not in _NOT_ADDITIVE)
        )
        for key, tags in FLOW_TAGS.items()
    }
    instants = {key: _by_priority(us_gaap, tags, instant_values) for key, tags in INSTANT_TAGS.items()}
    revenue = flows["revenue"]

    ends = sorted(revenue)

    # Each quarter's length: the period the filing states for it, or, for a
    # quarter derived from the year, the days since the quarter before.
    # Inclusive of both dates, as the gap between period ends is.
    reported_days = {
        end: (end - start).days + 1 for (start, end) in _latest_by_period(revenue_facts)
        if start is not None and _QUARTER_DAYS[0] <= (end - start).days <= _QUARTER_DAYS[1]
    }

    def quarter_days(end: date) -> int:
        if end in reported_days:
            return reported_days[end]
        earlier = [other for other in ends if other < end]
        return (end - earlier[-1]).days if earlier else 91

    # Quarter ends must be about a quarter apart: a stray short period (a
    # stub year, a restated month) is not a quarter of this series. And the
    # gap to the quarter before must be the later quarter's own length: a
    # 3-month quarter four months after the one before leaves a month out
    # (FedEx's change of fiscal year reported June 2026 on its own), and the
    # run stops there rather than present the two as consecutive.
    kept = [ends[-1]]
    for end in reversed(ends[:-1]):
        gap = (kept[-1] - end).days
        if _QUARTER_DAYS[0] <= gap <= _QUARTER_DAYS[1]:
            if gap > quarter_days(kept[-1]) + SAME_LENGTH_DAYS:
                break
            kept.append(end)
        if len(kept) == QUARTERS_RETURNED:
            break
    kept.reverse()

    quarters: list[Quarter] = []
    for index, end in enumerate(kept):
        identity = _period_identity(revenue_facts, end)
        fiscal_year = identity.get("fy") if identity else None
        fiscal_period = identity.get("fp") if identity else None
        if fiscal_period == "FY":
            fiscal_period = "Q4"
        label = f"{fiscal_period} FY{fiscal_year}" if fiscal_period and fiscal_year else end.isoformat()
        values: dict[str, Optional[float]] = {key: series.get(end) for key, series in flows.items()}
        values.update({key: series.get(end) for key, series in instants.items()})
        quarters.append(Quarter(
            period_end=end, label=label, fiscal_year=fiscal_year, fiscal_period=fiscal_period,
            form=(identity or {}).get("form"), filed=_day((identity or {}).get("filed")),
            filing_url=_filing_url(cik, (identity or {}).get("accn")),
            days=quarter_days(end),
            values=values,
        ))
    # An investment line a company tagged in some quarters and not others is
    # unknown in the gaps, not zero: adding it up as zero would invent a fall
    # in cash out of a change of tag (NVIDIA's marketable securities did
    # this). Unless the line was too small to matter: Alphabet stopped
    # tagging $0.3B of long-term investments in 2025, and calling that
    # "unknown" blanked a $265B cash figure. A line counts only if it was
    # once a material share of cash and investments.
    sometimes = {
        key for key in _INVESTMENT_PARTS
        if any(_is_material_investment(quarter, key) for quarter in quarters)
    }
    for quarter in quarters:
        _derive(quarter, frozenset(sometimes))
    return quarters


_INVESTMENT_PARTS = ("short_term_investments", "long_term_investments")


def _is_material_investment(quarter: Quarter, key: str) -> bool:
    """Whether `key` was at least INVESTMENT_PART_MATERIAL of the quarter's
    cash plus tagged investments."""
    value = quarter.get(key)
    if value is None:
        return False
    whole = sum(quarter.get(part) or 0 for part in ("cash",) + _INVESTMENT_PARTS)
    return whole <= 0 or value / whole >= INVESTMENT_PART_MATERIAL


def _ratio(numerator: Optional[float], denominator: Optional[float]) -> Optional[float]:
    if numerator is None or denominator is None or denominator == 0:
        return None
    return numerator / denominator


def _derive(q: Quarter, sometimes: frozenset = frozenset()) -> None:
    """Figures that are arithmetic on what the filing reports.

    `sometimes` names balance-sheet parts the company reports in at least
    one quarter of the window; a quarter missing one of them has an unknown
    total rather than a smaller one.
    """
    v = q.values
    revenue = v.get("revenue")
    if v.get("gross_profit") is None and revenue is not None and v.get("cost_of_revenue") is not None:
        v["gross_profit"] = revenue - v["cost_of_revenue"]
    v["gross_margin"] = _ratio(v.get("gross_profit"), revenue)
    v["operating_margin"] = _ratio(v.get("operating_income"), revenue)
    v["net_margin"] = _ratio(v.get("net_income"), revenue)
    if v.get("eps_diluted") is not None:
        v["eps_diluted"] = round(v["eps_diluted"], 2)

    rd, sga = v.get("research_and_development"), v.get("selling_general_admin")
    v["operating_expenses"] = (rd or 0) + (sga or 0) if (rd is not None or sga is not None) else None

    cfo, capex = v.get("operating_cash_flow"), v.get("capital_expenditure")
    v["free_cash_flow"] = cfo - capex if cfo is not None and capex is not None else None
    v["free_cash_flow_margin"] = _ratio(v.get("free_cash_flow"), revenue)
    net_income = v.get("net_income")
    v["cash_conversion"] = _ratio(cfo, net_income) if net_income and net_income > 0 else None

    def total(parts: list[str], required: Optional[str] = None) -> Optional[float]:
        if required is not None and v.get(required) is None:
            return None
        if any(part in sometimes and v.get(part) is None for part in parts):
            return None
        present = [v[part] for part in parts if v.get(part) is not None]
        return sum(present) if present or required is None else None

    investments = total(["short_term_investments", "long_term_investments"])
    cash = v.get("cash")
    v["cash_and_investments"] = cash + (investments or 0) if cash is not None and investments is not None else None

    # Debt: the tagged total when there is one, otherwise the long-term part
    # plus whatever falls due within a year. A missing current portion or
    # missing commercial paper is read as none outstanding — companies stop
    # tagging a line when it reaches zero.
    if v.get("term_debt") is not None:
        term_debt: Optional[float] = v["term_debt"]
    elif v.get("term_debt_noncurrent") is not None:
        term_debt = v["term_debt_noncurrent"] + (v.get("term_debt_current") or 0)
    elif v.get("term_debt_current") is not None:
        term_debt = v["term_debt_current"]
    else:
        # No debt tag is not a filed zero. Berkshire Hathaway reports its
        # notes payable under its own tags, and "none tagged means none
        # owed" gave it $0 of debt. Unknown, and net cash with it.
        term_debt = None
    v["debt"] = term_debt + (v.get("short_term_borrowings") or 0) if term_debt is not None else None
    v["net_cash"] = (
        v["cash_and_investments"] - v["debt"]
        if v["cash_and_investments"] is not None and v["debt"] is not None else None
    )

    daily_sales = _ratio(revenue, q.days)
    v["days_sales_outstanding"] = _ratio(v.get("receivables"), daily_sales)
    daily_cost = _ratio(v.get("cost_of_revenue"), q.days)
    v["days_inventory"] = _ratio(v.get("inventory"), daily_cost)
    v["stock_compensation_share"] = _ratio(v.get("stock_compensation"), revenue)
    # RPO against a year of revenue at this quarter's rate (days-weighted, so
    # a 16-week quarter is not read as a bigger year). Missing RPO stays None.
    v["rpo_to_revenue"] = _ratio(v.get("remaining_performance_obligation"), _ratio(revenue * 365, q.days)
                                 if revenue is not None and revenue > 0 else None)

    buybacks, dividends = v.get("buybacks"), v.get("dividends")
    v["returned_to_shareholders"] = (
        (buybacks or 0) + (dividends or 0) if (buybacks is not None or dividends is not None) else None
    )


def comparable_lengths(days: int, other_days: int) -> bool:
    return abs(days - other_days) <= SAME_LENGTH_DAYS


def _weeks(days: int) -> str:
    return f"{round(days / 7)} weeks"


def _add_growth(quarters: list[Quarter]) -> None:
    for index, quarter in enumerate(quarters):
        year_ago = quarters[index - 4] if index >= 4 else None
        if year_ago is not None and not comparable_lengths(quarter.days, year_ago.days):
            year_ago = None
        base = year_ago.get("revenue") if year_ago else None
        now = quarter.get("revenue")
        quarter.values["revenue_growth_yoy"] = now / base - 1 if now is not None and base and base > 0 else None


# ── Metric trends ────────────────────────────────────────────────────────────

# key, label, group, unit, which direction is the good one
METRICS: list[tuple[str, str, str, str, str]] = [
    ("revenue", "Revenue", "Growth", "usd", "up"),
    ("revenue_growth_yoy", "Revenue growth, year over year", "Growth", "percent", "up"),
    ("net_income", "Net income", "Growth", "usd", "up"),
    ("eps_diluted", "Earnings per share, diluted", "Growth", "per_share", "up"),
    ("gross_margin", "Gross margin", "Profitability", "percent", "up"),
    ("operating_margin", "Operating margin", "Profitability", "percent", "up"),
    ("net_margin", "Net margin", "Profitability", "percent", "up"),
    ("operating_expenses", "R&D and SG&A", "Profitability", "usd", "none"),
    ("operating_cash_flow", "Operating cash flow", "Cash", "usd", "up"),
    ("capital_expenditure", "Capital spending", "Cash", "usd", "none"),
    ("free_cash_flow", "Free cash flow", "Cash", "usd", "up"),
    ("free_cash_flow_margin", "Free cash flow margin", "Cash", "percent", "up"),
    ("cash_conversion", "Operating cash flow ÷ net income", "Cash", "ratio", "up"),
    ("cash_and_investments", "Cash and investments", "Balance sheet", "usd", "up"),
    ("debt", "Debt", "Balance sheet", "usd", "down"),
    ("net_cash", "Net cash (cash less debt)", "Balance sheet", "usd", "up"),
    ("receivables", "Receivables", "Balance sheet", "usd", "none"),
    ("days_sales_outstanding", "Days of sales uncollected", "Balance sheet", "days", "down"),
    ("inventory", "Inventory", "Balance sheet", "usd", "none"),
    ("days_inventory", "Days of inventory", "Balance sheet", "days", "down"),
    ("deferred_revenue", "Deferred revenue", "Balance sheet", "usd", "up"),
    ("remaining_performance_obligation", "Contracted revenue (RPO)", "Balance sheet", "usd", "none"),
    ("rpo_to_revenue", "RPO ÷ a year of revenue", "Balance sheet", "ratio", "none"),
    ("diluted_shares", "Diluted shares", "Shareholders", "shares", "down"),
    ("returned_to_shareholders", "Buybacks and dividends", "Shareholders", "usd", "none"),
    ("stock_compensation_share", "Stock compensation ÷ revenue", "Shareholders", "percent", "down"),
]


def _change(now: Optional[float], then: Optional[float], kind: str) -> Optional[float]:
    if now is None or then is None:
        return None
    if kind == "relative":
        # A base at or below zero has no meaningful percentage change.
        return now / then - 1 if then > 0 else None
    return now - then


def _run_note(values: list[Optional[float]]) -> Optional[str]:
    """A fact about the series: an extreme, or an unbroken run."""
    known = [value for value in values if value is not None]
    if len(known) < 4 or values[-1] is None:
        return None
    latest = values[-1]
    if latest == max(known) and known.count(latest) == 1:
        return f"Highest of the last {len(known)} quarters."
    if latest == min(known) and known.count(latest) == 1:
        return f"Lowest of the last {len(known)} quarters."
    run, direction = 0, 0
    for later, earlier in zip(reversed(values), reversed(values[:-1])):
        if later is None or earlier is None or later == earlier:
            break
        step = 1 if later > earlier else -1
        if direction and step != direction:
            break
        direction, run = step, run + 1
    if run >= 3:
        return f"{'Up' if direction > 0 else 'Down'} {run} quarters in a row."
    return None


# Figures that add up over the days of a quarter, so a longer quarter has more
# of them. Margins, balance-sheet amounts, share counts and day counts do not,
# and nor does year-over-year growth, which `_add_growth` only computes
# against a quarter of the same length.
LENGTH_DEPENDENT = {
    "revenue", "net_income", "eps_diluted", "operating_expenses",
    "operating_cash_flow", "capital_expenditure", "free_cash_flow", "returned_to_shareholders",
}


def build_metrics(quarters: list[Quarter]) -> list[MetricTrend]:
    trends: list[MetricTrend] = []
    latest_q = quarters[-1]
    prior_q = quarters[-2] if len(quarters) >= 2 else None
    year_ago_q = quarters[-5] if len(quarters) >= 5 else None
    qoq_ok = prior_q is not None and comparable_lengths(latest_q.days, prior_q.days)
    yoy_ok = year_ago_q is not None and comparable_lengths(latest_q.days, year_ago_q.days)
    mixed = len({round(q.days / 7) for q in quarters}) > 1
    for key, label, group, unit, better in METRICS:
        values = [quarter.get(key) for quarter in quarters]
        if all(value is None for value in values):
            continue
        kind = {"percent": "points", "ratio": "absolute", "days": "absolute"}.get(unit, "relative")
        if key == "net_cash":
            kind = "absolute"   # it crosses zero, where a percentage means nothing
        latest = values[-1]
        change_qoq = _change(latest, values[-2] if len(values) >= 2 else None, kind)
        change_yoy = _change(latest, values[-5] if len(values) >= 5 else None, kind)
        note = _run_note(values)
        if key in LENGTH_DEPENDENT:
            # Not compared across quarters of different lengths, and no high
            # or low claimed when the longer quarters would win by length.
            if not qoq_ok:
                change_qoq = None
            if not yoy_ok:
                change_yoy = None
            if prior_q is not None and not qoq_ok:
                note = (f"This quarter was {_weeks(latest_q.days)} and the one before {_weeks(prior_q.days)}, "
                        "so the change from last quarter is left out.")
            elif mixed:
                note = "Quarters here run from " + _weeks(min(q.days for q in quarters)) + " to " + \
                    _weeks(max(q.days for q in quarters)) + ", so highs, lows and runs are not compared."
        trends.append(MetricTrend(
            key=key, label=label, group=group, unit=unit, better=better, values=values, latest=latest,
            change_qoq=change_qoq, change_yoy=change_yoy, change_kind=kind, note=note,
        ))
    return trends


# ── Findings ─────────────────────────────────────────────────────────────────

def _money(value: float) -> str:
    sign, amount = ("-" if value < 0 else ""), abs(value)
    if amount >= 1e9:
        return f"{sign}${amount / 1e9:.1f}B"
    if amount >= 1e6:
        return f"{sign}${amount / 1e6:.0f}M"
    return f"{sign}${amount:,.0f}"


def _pct(value: float, signed: bool = False) -> str:
    return f"{value * 100:+.1f}%" if signed else f"{value * 100:.1f}%"


def _points(value: float) -> str:
    return f"{abs(value) * 100:.1f} point{'s' if abs(value) * 100 != 1 else ''}"


def _moved(value: float) -> str:
    return "up" if value > 0 else "down"


def build_findings(quarters: list[Quarter]) -> list[Finding]:
    if len(quarters) < 2:
        return []
    now, prior = quarters[-1], quarters[-2]
    year_ago = quarters[-5] if len(quarters) >= 5 else None
    findings: list[Finding] = []

    def rel(key: str, base: Optional[Quarter]) -> Optional[float]:
        # A flow figure is not compared across quarters of different lengths.
        if base is not None and key in LENGTH_DEPENDENT and not comparable_lengths(now.days, base.days):
            return None
        return _change(now.get(key), base.get(key) if base else None, "relative")

    def diff(key: str, base: Optional[Quarter]) -> Optional[float]:
        return _change(now.get(key), base.get(key) if base else None, "points")

    # Revenue: level, and whether year-over-year growth is speeding up.
    revenue = now.get("revenue")
    revenue_qoq, revenue_yoy = rel("revenue", prior), rel("revenue", year_ago)
    if revenue is not None and (revenue_qoq is not None or revenue_yoy is not None):
        parts = []
        if revenue_yoy is not None:
            parts.append(f"{_pct(revenue_yoy, True)} from a year ago")
        if revenue_qoq is not None:
            parts.append(f"{_pct(revenue_qoq, True)} from last quarter")
        detail = f"Revenue was {_money(revenue)}, {' and '.join(parts)}."
        if not comparable_lengths(now.days, prior.days):
            detail += (f" This quarter was {_weeks(now.days)} and the one before {_weeks(prior.days)}, "
                       "so it is not compared with last quarter.")
        severity = "info"
        growth_now, growth_before = now.get("revenue_growth_yoy"), prior.get("revenue_growth_yoy")
        if growth_now is not None and growth_before is not None:
            shift = growth_now - growth_before
            if abs(shift) >= GROWTH_SHIFT_POINTS:
                verb = "sped up" if shift > 0 else "slowed"
                detail += f" Year-over-year growth {verb} from {_pct(growth_before)} to {_pct(growth_now)}."
                severity = "good" if shift > 0 and growth_now > 0 else "watch"
        if revenue_yoy is not None and revenue_yoy < 0:
            severity = "watch"
        fell = (revenue_yoy if revenue_yoy is not None else revenue_qoq or 0) < 0
        if fell:
            title = "Revenue fell"
        elif severity == "watch":
            title = "Revenue growth slowed"
        elif severity == "good":
            title = "Revenue growth sped up"
        else:
            title = "Revenue grew"
        findings.append(Finding(severity, "growth", title, detail, ["revenue", "revenue_growth_yoy"]))

    # Gross margin.
    margin = now.get("gross_margin")
    margin_qoq, margin_yoy = diff("gross_margin", prior), diff("gross_margin", year_ago)
    shifts = [shift for shift in (margin_qoq, margin_yoy) if shift is not None]
    if margin is not None and any(abs(shift) >= MARGIN_SHIFT_POINTS for shift in shifts):
        def said(shift: float, against: str) -> str:
            if abs(shift) < 0.0005:
                return f"unchanged from {against}"
            return f"{_moved(shift)} {_points(shift)} from {against}"

        parts = []
        if margin_qoq is not None:
            parts.append(said(margin_qoq, "last quarter"))
        if margin_yoy is not None:
            parts.append(said(margin_yoy, "a year ago"))
        narrowed = any(shift <= -MARGIN_SHIFT_POINTS for shift in shifts)
        findings.append(Finding(
            "watch" if narrowed else "good", "margins",
            "Gross margin narrowed" if narrowed else "Gross margin widened",
            f"Gross margin was {_pct(margin)}, {' and '.join(parts)}. "
            + ("Each dollar of sales cost more to deliver." if narrowed else "Each dollar of sales cost less to deliver."),
            ["gross_margin"],
        ))

    # Operating leverage: did costs grow slower or faster than sales?
    opex_yoy, op_margin_yoy = rel("operating_expenses", year_ago), diff("operating_margin", year_ago)
    if (opex_yoy is not None and revenue_yoy is not None and op_margin_yoy is not None
            and abs(op_margin_yoy) >= MARGIN_SHIFT_POINTS and year_ago is not None):
        widened = op_margin_yoy > 0
        findings.append(Finding(
            "good" if widened else "watch", "margins",
            # Named for the margin, which sets the severity. Naming it for
            # the cost line produced "Costs grew faster than sales" filed as
            # an improvement whenever the margin widened anyway.
            "Operating margin widened" if widened else "Operating margin narrowed",
            f"Operating margin went from {_pct(year_ago.get('operating_margin') or 0)} a year ago to "
            f"{_pct(now.get('operating_margin') or 0)}. R&D and SG&A changed {_pct(opex_yoy, True)} "
            f"against {_pct(revenue_yoy, True)} for revenue.",
            ["operating_margin", "operating_expenses"],
        ))

    # Receivables against sales.
    receivables_qoq = rel("receivables", prior)
    dso_now, dso_before = now.get("days_sales_outstanding"), prior.get("days_sales_outstanding")
    if receivables_qoq is not None and revenue_qoq is not None and dso_now is not None and dso_before is not None:
        gap, days = receivables_qoq - revenue_qoq, dso_now - dso_before
        # Many businesses collect more slowly in the same quarter every year
        # (a product launch late in the quarter). Where a year-ago figure
        # exists, the build has to show against that quarter too.
        dso_year_ago = year_ago.get("days_sales_outstanding") if year_ago else None
        beyond_seasonal = dso_year_ago is None or dso_now - dso_year_ago >= DAYS_SHIFT
        if gap >= RECEIVABLES_GAP_POINTS and days >= DAYS_SHIFT and beyond_seasonal:
            findings.append(Finding(
                "watch", "balance_sheet", "Receivables grew faster than sales",
                f"Receivables rose {_pct(receivables_qoq)} in the quarter to {_money(now.get('receivables') or 0)}; "
                f"revenue changed {_pct(revenue_qoq, True)}. Uncollected sales went from {dso_before:.0f} to {dso_now:.0f} days' worth "
                + (f"({dso_year_ago:.0f} in the same quarter a year ago): " if dso_year_ago is not None else "")
                + "more of the quarter's revenue has been booked but not yet paid for.",
                ["receivables", "days_sales_outstanding"],
            ))
        elif days <= -DAYS_SHIFT and (dso_year_ago is None or dso_now - dso_year_ago <= -DAYS_SHIFT):
            findings.append(Finding(
                "good", "balance_sheet", "Customers paid faster",
                f"Uncollected sales fell from {dso_before:.0f} to {dso_now:.0f} days' worth; receivables are {_money(now.get('receivables') or 0)}.",
                ["receivables", "days_sales_outstanding"],
            ))

    # Inventory against cost of sales.
    dio_now, dio_before = now.get("days_inventory"), prior.get("days_inventory")
    inventory_qoq = rel("inventory", prior)
    if dio_now is not None and dio_before is not None and inventory_qoq is not None:
        days = dio_now - dio_before
        dio_year_ago = year_ago.get("days_inventory") if year_ago else None
        if dio_year_ago is not None:
            days = dio_now - dio_year_ago    # against the same quarter, not the last one
            dio_before = dio_year_ago
        if abs(days) >= INVENTORY_DAYS_SHIFT:
            built = days > 0
            findings.append(Finding(
                "watch" if built else "info", "balance_sheet",
                "Inventory built up" if built else "Inventory ran down",
                f"Inventory changed {_pct(inventory_qoq, True)} in the quarter to {_money(now.get('inventory') or 0)}: "
                f"{dio_now:.0f} days of cost of sales, against {dio_before:.0f} "
                + ("in the same quarter a year ago." if dio_year_ago is not None else "last quarter."),
                ["inventory", "days_inventory"],
            ))

    # Cash behind the profit.
    conversion, cfo, net_income = now.get("cash_conversion"), now.get("operating_cash_flow"), now.get("net_income")
    if conversion is not None and cfo is not None and net_income is not None and conversion < CASH_CONVERSION_FLOOR:
        findings.append(Finding(
            "watch", "cash", "Profit ran ahead of cash",
            f"Operating cash flow was {_money(cfo)} against net income of {_money(net_income)} — "
            f"{conversion * 100:.0f} cents of cash for each dollar of reported profit.",
            ["cash_conversion", "operating_cash_flow"],
        ))
    free_cash_flow = now.get("free_cash_flow")
    if free_cash_flow is not None and free_cash_flow < 0:
        findings.append(Finding(
            "watch", "cash", "Free cash flow was negative",
            f"Operating cash flow of {_money(cfo or 0)} did not cover capital spending of {_money(now.get('capital_expenditure') or 0)}.",
            ["free_cash_flow"],
        ))

    # Capital spending.
    capex_yoy, capex = rel("capital_expenditure", year_ago), now.get("capital_expenditure")
    if capex_yoy is not None and capex is not None and capex_yoy >= CAPEX_JUMP and revenue and capex / revenue >= 0.03:
        findings.append(Finding(
            "info", "cash", "Capital spending stepped up",
            f"Capital spending was {_money(capex)}, {_pct(capex_yoy, True)} from a year ago and {_pct(capex / revenue)} of revenue.",
            ["capital_expenditure"],
        ))

    # Net income from outside operations.
    operating_income = now.get("operating_income")
    if net_income is not None and operating_income is not None and operating_income > 0 and net_income > operating_income:
        findings.append(Finding(
            "info", "growth", "Net income exceeded operating income",
            f"Net income was {_money(net_income)} on operating income of {_money(operating_income)}: "
            f"{_money(net_income - operating_income)} more came from outside operations (investment gains, interest or tax items) than tax took away.",
            ["net_income"],
        ))

    # Share count.
    shares_yoy = rel("diluted_shares", year_ago)
    if shares_yoy is not None:
        buybacks = now.get("buybacks")
        if shares_yoy <= SHARE_COUNT_BUYBACK:
            findings.append(Finding(
                "good", "shareholders", "Share count fell",
                f"Diluted shares are {_pct(abs(shares_yoy))} lower than a year ago"
                + (f"; {_money(buybacks)} went to buybacks this quarter." if buybacks else "."),
                ["diluted_shares", "returned_to_shareholders"],
            ))
        elif shares_yoy >= SHARE_COUNT_DILUTION:
            findings.append(Finding(
                "watch", "shareholders", "Share count rose",
                f"Diluted shares are {_pct(shares_yoy)} higher than a year ago: each share owns a smaller part of the company.",
                ["diluted_shares"],
            ))

    # Paying out more than it brought in.
    returned = now.get("returned_to_shareholders")
    if returned and free_cash_flow is not None and free_cash_flow > 0 and returned > free_cash_flow:
        findings.append(Finding(
            "info", "shareholders", "Returned more than it generated",
            f"Buybacks and dividends were {_money(returned)} against free cash flow of {_money(free_cash_flow)}; "
            "the difference came from cash on hand or borrowing.",
            ["returned_to_shareholders", "free_cash_flow"],
        ))

    # Stock compensation.
    comp_share = now.get("stock_compensation_share")
    if comp_share is not None and comp_share >= STOCK_COMP_HEAVY:
        findings.append(Finding(
            "watch", "shareholders", "Stock compensation is a large cost",
            f"Stock compensation was {_money(now.get('stock_compensation') or 0)}, {_pct(comp_share)} of revenue. "
            "It is a real cost that operating cash flow adds back.",
            ["stock_compensation_share"],
        ))

    # Debt.
    debt_qoq, debt = rel("debt", prior), now.get("debt")
    if debt_qoq is not None and debt is not None and debt_qoq >= DEBT_JUMP:
        findings.append(Finding(
            "watch", "balance_sheet", "Debt rose",
            f"Debt rose {_pct(debt_qoq)} in the quarter to {_money(debt)}.", ["debt", "net_cash"],
        ))
    net_cash_now, net_cash_before = now.get("net_cash"), prior.get("net_cash")
    if net_cash_now is not None and net_cash_before is not None and (net_cash_now < 0) != (net_cash_before < 0):
        to_debt = net_cash_now < 0
        findings.append(Finding(
            "watch" if to_debt else "good", "balance_sheet",
            "Moved to net debt" if to_debt else "Moved to net cash",
            f"Cash and investments less debt went from {_money(net_cash_before)} to {_money(net_cash_now)}.",
            ["net_cash"],
        ))

    # Purchase commitments, when the company tags them.
    commitments, commitments_before = now.get("purchase_commitments"), prior.get("purchase_commitments")
    if commitments is not None and commitments_before is not None and commitments_before > 0:
        change = commitments / commitments_before - 1
        if abs(change) >= 0.25:
            findings.append(Finding(
                "watch" if change > 0 else "info", "balance_sheet",
                "Purchase commitments rose" if change > 0 else "Purchase commitments fell",
                f"Purchase commitments were {_money(commitments)}, {_pct(change, True)} from {_money(commitments_before)} a quarter earlier. "
                "These are orders the company has promised to pay for.",
                ["purchase_commitments"],
            ))

    order = {"watch": 0, "good": 1, "info": 2}
    findings.sort(key=lambda finding: order.get(finding.severity, 3))
    return findings


# ── The one fact furthest from the company's own history ─────────────────────
#
# Each candidate is a figure that does not grow just because the business
# does: a margin, a share of revenue, a day count, debt or net cash as a share
# of total assets, the share count. Raw revenue, profit, receivables,
# inventory and cash are never candidates (they rise with a growing company;
# their ratios stand in for them), and nor is any LENGTH_DEPENDENT flow.
#
# The score, for the latest quarter Q against the eight before it:
#
#     score = (|Q − the same quarter a year earlier| + how far Q sits outside
#              the range of the eight prior quarters) / that range
#
# The year-earlier reference keeps a season from winning (Apple's December
# quarter is set against last December, not September). Scaling by the
# metric's own range measures it against its own history, not other
# companies or a fixed line. A metric moving in a straight line scores 0.71
# (4/7 + 1/7), so steady growth or decline stays under the cut-off; a figure
# has to have moved a whole range's worth from a year earlier to lead.
#
# The range is floored (UNUSUAL_RANGE_FLOOR), so a figure that has barely
# moved for two years cannot score high on a small wobble.
#
# Four guards, each from a fault seen on 41 large companies (review of #458):
#   - a single one-quarter event in the prior quarters is left out of the
#     range (`_one_event`); if the year-earlier quarter is that event, the
#     figure is not ranked at all;
#   - a ratio over a flow (cash conversion, days of inventory) needs that
#     flow to be at least 5% of revenue in both quarters compared;
#   - the share count needs a 5% move from a year earlier;
#   - buybacks count only in a record quarter (they are lumpy).
UNUSUAL_CUTOFF = 1.0             # to lead
ALSO_UNUSUAL_CUTOFF = 0.75       # to sit beneath the lead: past what a steady trend scores (0.71)
ALSO_UNUSUAL_MAX = 2
# Materiality: the amount a figure is about (the inventory, the receivables,
# a year of capital spending or buybacks at the quarter's rate, the debt or
# cash) must be at least this share of total assets, now or a year earlier.
# 2% keeps Microsoft's $1.8B of inventory (0.3% of its assets) from leading
# on a jump in "days of inventory", and keeps every line that matters to the
# balance sheet in.
UNUSUAL_MATERIAL_SHARE_OF_ASSETS = 0.02
UNUSUAL_MIN_PRIOR_QUARTERS = 6   # known values among the prior quarters before a range means anything
# Range floors, by what is being ranked. Percentages: 5 points, so a margin
# that has held within a point or two for two years cannot outrank a margin
# that halved on a 2.7-point dip (Meta's gross margin led over its operating
# margin falling from 40.1% to 20.1% with a 2-point floor). The share count:
# 10% of the count, so a 5-6% move cannot outrank a collapse in cash flow.
UNUSUAL_RANGE_FLOOR = {"percent": 0.05, "days": 5.0, "ratio": 0.20, "assets_share": 0.02, "shares": 0.10}
# A share count is a candidate only when it moved at least this much from a
# year earlier: less than that is routine buyback or dilution, not news.
SHARE_COUNT_MIN_MOVE = 0.05
# A ratio whose denominator is a flow (net income for cash conversion, cost
# of sales for days of inventory) is a candidate only when that denominator
# is at least this share of revenue in both quarters compared. Near zero, the
# ratio explodes: Johnson & Johnson's cash conversion read 36.76 times net
# income in a quarter whose net margin was 0.8%, and outranked the margin.
UNUSUAL_MIN_DENOMINATOR_SHARE = 0.05
# Buybacks are said as an event when the quarter's are at least this multiple
# of the largest in the prior quarters shown.
BUYBACK_EVENT_MULTIPLE = 2.0
# A debt change in the latest quarter is said as an event when the quarter's
# step is at least this large and is most of the change from a year earlier.
DEBT_EVENT_STEP = 0.20

_NUMBER_WORDS = {2: "two", 3: "three", 4: "four", 5: "five", 6: "six", 7: "seven", 8: "eight", 9: "nine"}
_MINUS = "\u2212"


def _per_year(q: Quarter, key: str) -> Optional[float]:
    value = q.get(key)
    return value * 365 / q.days if value is not None and q.days else None


def _share_of_assets(q: Quarter, key: str) -> Optional[float]:
    value, assets = q.get(key), q.get("total_assets")
    return value / assets if value is not None and assets and assets > 0 else None


@dataclass(frozen=True)
class _Candidate:
    key: str
    label: str
    unit: str                    # what is shown: usd | percent | days | ratio | shares
    scale: str                   # which range floor: percent | days | ratio | assets_share | shares
    flow: bool                   # built from flows: the year-earlier quarter must be the same length
    family: str                  # facts that are one fact said twice; only the higher scorer is kept
    shown: object                # Quarter -> the figure stated
    scored: object               # Quarter -> the figure ranked
    behind: object               # Quarter -> the amount it is about, for the materiality floor; None = always material
    denominator: Optional[str] = None   # a flow whose share of revenue must clear UNUSUAL_MIN_DENOMINATOR_SHARE


def _ratio_of(numerator: str, denominator: str):
    return lambda q: _ratio(q.get(numerator), q.get(denominator))


def _net_cash_behind(q: Quarter) -> Optional[float]:
    parts = [abs(q.get(key)) for key in ("cash_and_investments", "debt") if q.get(key) is not None]
    return max(parts) if parts else None


_CANDIDATES: list[_Candidate] = [
    _Candidate("gross_margin", "Gross margin", "percent", "percent", True, "gross_margin",
               lambda q: q.get("gross_margin"), lambda q: q.get("gross_margin"), lambda q: _per_year(q, "revenue")),
    _Candidate("operating_margin", "Operating margin", "percent", "percent", True, "operating_margin",
               lambda q: q.get("operating_margin"), lambda q: q.get("operating_margin"), lambda q: _per_year(q, "revenue")),
    _Candidate("net_margin", "Net margin", "percent", "percent", True, "net_margin",
               lambda q: q.get("net_margin"), lambda q: q.get("net_margin"), lambda q: _per_year(q, "revenue")),
    _Candidate("free_cash_flow_margin", "Free cash flow ÷ revenue", "percent", "percent", True, "free_cash_flow_margin",
               lambda q: q.get("free_cash_flow_margin"), lambda q: q.get("free_cash_flow_margin"),
               lambda q: _per_year(q, "revenue")),
    _Candidate("cash_conversion", "Operating cash flow ÷ net income", "ratio", "ratio", True, "cash_conversion",
               lambda q: q.get("cash_conversion"), lambda q: q.get("cash_conversion"),
               lambda q: _per_year(q, "net_income"), denominator="net_income"),
    _Candidate("capital_expenditure_share", "Capital spending ÷ revenue", "percent", "percent", True, "capital_expenditure",
               _ratio_of("capital_expenditure", "revenue"), _ratio_of("capital_expenditure", "revenue"),
               lambda q: _per_year(q, "capital_expenditure")),
    _Candidate("buybacks", "Buybacks", "usd", "percent", True, "buybacks",
               lambda q: q.get("buybacks"), _ratio_of("buybacks", "revenue"), lambda q: _per_year(q, "buybacks")),
    _Candidate("stock_compensation_share", "Stock compensation ÷ revenue", "percent", "percent", True, "stock_compensation",
               lambda q: q.get("stock_compensation_share"), lambda q: q.get("stock_compensation_share"),
               lambda q: _per_year(q, "stock_compensation")),
    _Candidate("days_sales_outstanding", "Days of sales uncollected", "days", "days", False, "receivables",
               lambda q: q.get("days_sales_outstanding"), lambda q: q.get("days_sales_outstanding"),
               lambda q: q.get("receivables")),
    _Candidate("days_inventory", "Days of inventory", "days", "days", False, "inventory",
               lambda q: q.get("days_inventory"), lambda q: q.get("days_inventory"), lambda q: q.get("inventory"),
               denominator="cost_of_revenue"),
    _Candidate("debt", "Debt", "usd", "assets_share", False, "debt",
               lambda q: q.get("debt"), lambda q: _share_of_assets(q, "debt"), lambda q: q.get("debt")),
    _Candidate("net_cash", "Net cash (cash less debt)", "usd", "assets_share", False, "debt",
               lambda q: q.get("net_cash"), lambda q: _share_of_assets(q, "net_cash"), _net_cash_behind),
    _Candidate("diluted_shares", "Diluted shares", "shares", "shares", False, "diluted_shares",
               lambda q: q.get("diluted_shares"), lambda q: q.get("diluted_shares"), lambda q: None),
    # K5a: contracted revenue not yet recognised, against a year of revenue.
    # A flow ratio (revenue is a flow), so never set against a year-earlier
    # quarter of another length; no special case beyond that.
    _Candidate("rpo_to_revenue", "RPO ÷ a year of revenue", "ratio", "ratio", True, "rpo",
               lambda q: q.get("rpo_to_revenue"), lambda q: q.get("rpo_to_revenue"),
               lambda q: q.get("remaining_performance_obligation")),
]


def _one_event(scored: list[Optional[float]], floor: float = 0.0) -> Optional[int]:
    """The index of a single one-quarter event among the prior quarters, if any.

    A prior quarter is an event (a one-off gain, a single huge buyback) when it
    sits further beyond the other prior quarters than their whole range (and
    than the metric's range floor, so float noise in a flat series is not an
    event), and
    the quarters either side of it are back within that range. Left in, it
    stretches the range so far that a real break in the latest quarter scores
    as ordinary: Johnson & Johnson's net margin of 0.8% scored 0.83 against a
    range stretched to 50.2% by one quarter's gain.

    Only one quarter is ever left out. A steady trend never qualifies (each
    step is far smaller than the range of the rest), and nor does a quarter
    the latest quarter has followed out to a new level (Chevron's net margin
    at 18.0% then 15.2%): that is not a one-quarter event."""
    prior = [(index, value) for index, value in enumerate(scored[:-1]) if value is not None]
    if len(prior) < 3:
        return None
    ordered = sorted(prior, key=lambda item: item[1])
    candidates = []
    for index, value in (ordered[-1], ordered[0]):
        rest = [v for i, v in prior if i != index]
        low, high = min(rest), max(rest)
        gap = value - high if value > high else low - value
        if gap <= max(high - low, floor):
            continue
        neighbours = [scored[i] for i in (index - 1, index + 1) if 0 <= i < len(scored)]
        if all(n is not None and low <= n <= high for n in neighbours):
            candidates.append((gap, index))
    return max(candidates)[1] if candidates else None


def _denominator_holds(q: Quarter, key: str) -> bool:
    value, revenue = q.get(key), q.get("revenue")
    return value is not None and bool(revenue) and revenue > 0 and value / revenue >= UNUSUAL_MIN_DENOMINATOR_SHARE


def _when(day: date) -> str:
    """The app's date style: "Oct 25, 2026"."""
    return f"{day.strftime('%b')} {day.day}, {day.year}"


def _spct(value: float) -> str:
    """A percentage in a finding sentence, with the same minus sign as money."""
    return _pct(value).replace("-", _MINUS)


def _signed_money(value: float) -> str:
    text = _money(abs(value))
    return f"{_MINUS}{text}" if value < 0 else f"+{text}"


def _share_count(value: float) -> str:
    return f"{value / 1e9:.2f}B" if value >= 1e9 else f"{value / 1e6:.0f}M"


def _shown(candidate: _Candidate, value: float) -> str:
    if candidate.unit == "percent":
        return _spct(value)
    if candidate.unit == "days":
        return f"{value:.1f} days"
    if candidate.unit == "ratio":
        return f"{value:.2f} times"
    if candidate.unit == "shares":
        return _share_count(value)
    if candidate.key == "net_cash":
        return _signed_money(value)
    return _money(value).replace("-", _MINUS)


def _gap(candidate: _Candidate, now: float, then: float) -> str:
    change = now - then
    if candidate.unit == "percent":
        return f"{_moved(change)} {_points(change)} from a year earlier" if abs(change) >= 0.0005 \
            else "unchanged from a year earlier"
    if candidate.unit == "days":
        return f"{abs(change):.1f} days {'more' if change > 0 else 'fewer'} than a year earlier"
    if candidate.key == "rpo_to_revenue":
        return f"{_moved(change)} {abs(change):.2f} years of revenue from a year earlier"
    if candidate.unit == "ratio":
        return f"{_moved(change)} {abs(change):.2f} from a year earlier"
    if candidate.unit == "shares":
        relative = now / then - 1 if then else 0.0
        return f"{abs(relative) * 100:.1f}% {'more' if relative > 0 else 'fewer'} than a year earlier"
    return f"{_money(abs(change))} {'higher' if change > 0 else 'lower'} than a year earlier"


def _unusual_sentence(candidate: _Candidate, quarters: list[Quarter],
                      now: float, then: float, extreme: Optional[str]) -> tuple[str, bool]:
    """Facts and dates only: the figure, its date, the figure a year before."""
    now_q, then_q, prior_q, count = quarters[-1], quarters[-5], quarters[-2], len(quarters)
    at = f"at {_when(now_q.period_end)}"
    during = f"in the quarter to {_when(now_q.period_end)}"
    tail = f", the {extreme} of the last {_NUMBER_WORDS.get(count, str(count))} quarters" if extreme else ""
    event = False
    if candidate.key == "buybacks":
        earlier = [q.get("buybacks") for q in quarters[:-1] if q.get("buybacks") is not None]
        event = bool(earlier) and now >= BUYBACK_EVENT_MULTIPLE * max(earlier) and now > 0
        return (f"{_money(now)} of stock was bought back {during}{tail}; "
                f"in the same quarter a year earlier it was {_money(then)}.", event)
    if candidate.key == "diluted_shares":
        return (f"Diluted shares were {_share_count(now)} {during}, "
                f"{_gap(candidate, now, then).replace(' than a year earlier', '')} than a year earlier "
                f"({_share_count(then)}){tail}.", event)
    if candidate.unit == "percent":
        subject = {"gross_margin": "Gross margin was", "operating_margin": "Operating margin was",
                   "net_margin": "Net margin was"}.get(candidate.key)
        if subject:
            head = f"{subject} {_spct(now)} {during}"
        else:
            noun = {"free_cash_flow_margin": "Free cash flow", "capital_expenditure_share": "Capital spending",
                    "stock_compensation_share": "Stock compensation"}[candidate.key]
            head = f"{noun} was {_spct(now)} of revenue {during}"
        return f"{head}{tail}; in the same quarter a year earlier it was {_spct(then)}.", event
    if candidate.key == "rpo_to_revenue":
        rpo_now = now_q.get("remaining_performance_obligation") or 0.0
        rpo_then = then_q.get("remaining_performance_obligation") or 0.0
        return (f"Remaining performance obligation was {_money(rpo_now)} {at}, {now:.2f} times a year of "
                f"revenue at the quarter's rate{tail}; a year earlier it was {_money(rpo_then)}, "
                f"{then:.2f} times.", event)
    if candidate.key == "cash_conversion":
        return (f"Operating cash flow was {now:.2f} times net income {during}{tail}; "
                f"in the same quarter a year earlier it was {then:.2f} times.", event)
    if candidate.key == "days_sales_outstanding":
        return (f"Receivables were {now:.1f} days of sales {at}{tail}; a year earlier they were {then:.1f}.", event)
    if candidate.key == "days_inventory":
        return (f"Inventory was {now:.1f} days of cost of sales {at}{tail}; a year earlier it was {then:.1f}.", event)
    if candidate.key == "net_cash":
        sentence = f"Cash less debt was {_signed_money(now)} {at}{tail}; a year earlier it was {_signed_money(then)}."
        # When debt is most of the change, the two debt figures are stated too.
        debt_now_v, debt_then_v = now_q.get("debt"), then_q.get("debt")
        if debt_now_v is not None and debt_then_v is not None and \
                abs(debt_now_v - debt_then_v) >= 0.5 * abs(now - then) > 0:
            sentence += f" Debt was {_money(debt_now_v)}, against {_money(debt_then_v)} a year earlier."
    else:
        sentence = f"Debt was {_money(now)} {at}{tail}; a year earlier it was {_money(then)}."
    # New debt (or debt repaid) in this quarter is an event: say its size.
    debt_now, debt_before, debt_then = now_q.get("debt"), (prior_q.get("debt") if prior_q else None), then_q.get("debt")
    if debt_now is not None and debt_before and debt_then is not None:
        step = debt_now - debt_before
        if abs(step) / debt_before >= DEBT_EVENT_STEP and abs(step) >= 0.5 * abs(debt_now - debt_then):
            event = True
            sentence += f" Debt {'rose' if step > 0 else 'fell'} {_money(abs(step))} in the quarter."
    return sentence, event


def rank_unusual(quarters: list[Quarter]) -> list[UnusualFact]:
    """Every candidate the latest quarter can be scored on, furthest first.

    Deterministic: ties keep the order of `_CANDIDATES`, and scores are
    rounded before sorting so float noise cannot swap two equal figures."""
    if len(quarters) < 5:
        return []
    now_q, then_q, prior_q = quarters[-1], quarters[-5], quarters[-2]
    count = len(quarters)
    ranked: list[tuple[float, int, UnusualFact]] = []
    for order, candidate in enumerate(_CANDIDATES):
        if candidate.flow and not comparable_lengths(now_q.days, then_q.days):
            continue
        scored = [candidate.scored(q) for q in quarters]
        now_s, then_s = scored[-1], scored[-5]
        prior = [value for value in scored[:-1] if value is not None]
        if now_s is None or then_s is None or len(prior) < UNUSUAL_MIN_PRIOR_QUARTERS:
            continue
        now, then = candidate.shown(now_q), candidate.shown(then_q)
        if now is None or then is None:
            continue
        if candidate.denominator is not None and not all(
            _denominator_holds(q, candidate.denominator) for q in (now_q, then_q)
        ):
            continue
        if candidate.scale == "shares" and (not then or abs(now / then - 1) < SHARE_COUNT_MIN_MOVE):
            continue
        if candidate.key == "buybacks" and now < max(value for value in (candidate.shown(q) for q in quarters)
                                                     if value is not None):
            continue    # lumpy: only a record quarter, a spike, is a break from history
        behind_now, behind_then = candidate.behind(now_q), candidate.behind(then_q)
        if candidate.scale != "shares":
            assets = [q.get("total_assets") for q in (now_q, then_q)]
            material = any(
                amount is not None and total and total > 0
                and abs(amount) / total >= UNUSUAL_MATERIAL_SHARE_OF_ASSETS
                for amount, total in zip((behind_now, behind_then), assets)
            )
            if not material:
                continue
        floor = UNUSUAL_RANGE_FLOOR[candidate.scale]
        if candidate.scale == "shares":
            floor *= abs(now_s)
        event_index = _one_event(scored, floor)
        if event_index == len(quarters) - 5:
            continue    # the year-earlier quarter was a one-off; a gap from it says nothing
        usual = [value for index, value in enumerate(scored[:-1]) if value is not None and index != event_index]
        spread = max(max(usual) - min(usual), floor)
        outside = max(0.0, now_s - max(usual), min(usual) - now_s)
        score = round((abs(now_s - then_s) + outside) / spread, 4)

        shown_series = [value for value in (candidate.shown(q) for q in quarters) if value is not None]
        extreme = None
        if len(shown_series) == count:
            if now == max(shown_series) and shown_series.count(now) == 1:
                extreme = "highest"
            elif now == min(shown_series) and shown_series.count(now) == 1:
                extreme = "lowest"
        sentence, event = _unusual_sentence(candidate, quarters, now, then, extreme)
        ranked.append((-score, order, UnusualFact(
            key=candidate.key, label=candidate.label, unit=candidate.unit, value=now,
            compared_with="the same quarter a year earlier", compared_value=then,
            compared_period_end=then_q.period_end, gap=_gap(candidate, now, then), score=score,
            extreme=extreme, event=event, quarter_label=now_q.label, period_end=now_q.period_end,
            form=now_q.form, filed=now_q.filed, filing_url=now_q.filing_url, sentence=sentence,
        )))
    ranked.sort(key=lambda item: (item[0], item[1]))
    return [fact for _, _, fact in ranked]


def pick_unusual(quarters: list[Quarter]) -> tuple[Optional[UnusualFact], list[UnusualFact], Optional[str]]:
    """The lead, up to two more, or the plain statement that nothing stands out.

    Two candidates in one family (debt and net cash) are one fact; only the
    higher-scoring one is kept."""
    ranked = rank_unusual(quarters)
    if not ranked:
        return None, [], None
    family = {candidate.key: candidate.family for candidate in _CANDIDATES}
    kept: list[UnusualFact] = []
    seen: set[str] = set()
    for fact in ranked:
        if family[fact.key] in seen:
            continue
        seen.add(family[fact.key])
        kept.append(fact)
    if kept[0].score < UNUSUAL_CUTOFF:
        prior = len(quarters) - 1
        return None, [], (f"Nothing in the latest quarter is far from its last "
                          f"{_NUMBER_WORDS.get(prior, str(prior))}.")
    also = [fact for fact in kept[1:] if fact.score >= ALSO_UNUSUAL_CUTOFF][:ALSO_UNUSUAL_MAX]
    return kept[0], also, None


# ── The whole thing ──────────────────────────────────────────────────────────

class NoQuarterlyData(ValueError):
    """The company files, but not in a form this reader understands."""


def analyse(company_facts: dict, symbol: str, cik: str, today: Optional[date] = None) -> FilingAnalysis:
    quarters = build_quarters(company_facts, cik)
    if quarters and ((today or date.today()) - quarters[-1].period_end).days > MAX_LATEST_AGE_DAYS:
        raise NoQuarterlyData(
            f"The most recent quarterly revenue in {symbol}'s SEC data is for the period ended "
            f"{quarters[-1].period_end.isoformat()}, which is too old to present as the latest quarter."
        )
    if len(quarters) < 2:
        us_gaap = (company_facts.get("facts") or {}).get("us-gaap") or {}
        filed_revenue = any(fact.get("form") in _PERIODIC_FORMS for fact in _pool(us_gaap, FLOW_TAGS["revenue"]))
        if filed_revenue:
            # The company files 10-Qs and 10-Ks with revenue in them; this
            # reader could not put them together as quarters. Say that, not a
            # reason that is untrue for it.
            raise NoQuarterlyData(
                f"{symbol} files revenue in its 10-Q / 10-K reports, but Livermore could not assemble "
                "at least two quarters from them."
            )
        raise NoQuarterlyData(
            f"{symbol} has no quarterly 10-Q / 10-K revenue data in the SEC's XBRL records. "
            "Foreign filers (20-F, 6-K) and very recent listings are not covered."
        )
    _add_growth(quarters)
    lead, also_unusual, nothing_unusual = pick_unusual(quarters)
    return FilingAnalysis(
        symbol=symbol.upper(), company_name=company_facts.get("entityName") or symbol.upper(), cik=str(cik),
        quarters=quarters, metrics=build_metrics(quarters), findings=build_findings(quarters),
        lead=lead, also_unusual=also_unusual, nothing_unusual=nothing_unusual,
    )
