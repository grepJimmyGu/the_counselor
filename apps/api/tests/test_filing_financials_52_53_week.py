"""Filers whose quarters are not all 13 weeks: Costco and other 52/53-week years.

Against Costco's real company facts (tests/fixtures/sec_companyfacts_cost.json,
the SEC's own data trimmed to the tags this reader uses and to periods ending
from June 2023, fetched 2026-12-27). Costco's fiscal quarters run 12, 12, 12
and 16 weeks (17 in a 53-week year), and its 10-K gives the fourth only as
part of the full year.

REGRESSION (2026-12-27): GET /api/company/COST/filings returned 404 "COST has
no quarterly 10-Q / 10-K revenue data ... Foreign filers ... are not covered."
The data was there. The reader took a quarter to be 75-105 days, so the
16-week fourth quarter (112 days) was never derived from the year less nine
months; without it the next quarter back was 196 days away, the run of
quarters stopped at one, and one quarter is refused as no data.
"""
from __future__ import annotations

import json
from datetime import date
from pathlib import Path

import pytest

from app.services import filing_financials as ff

COST = json.loads((Path(__file__).parent / "fixtures" / "sec_companyfacts_cost.json").read_text())
TODAY = date(2026, 12, 27)


@pytest.fixture(scope="module")
def cost() -> ff.FilingAnalysis:
    return ff.analyse(COST, "COST", "0000909832", today=TODAY)


def test_REGRESSION_costco_gives_nine_quarters_with_the_16_week_fourth_derived(cost):
    quarters = cost.quarters
    assert len(quarters) == ff.QUARTERS_RETURNED
    assert [q.period_end.isoformat() for q in quarters] == [
        "2024-11-24", "2025-02-16", "2025-05-11", "2025-08-31",
        "2025-11-23", "2026-02-15", "2026-05-10", "2026-08-30", "2026-11-22",
    ]
    assert quarters[-1].label == "Q1 FY2027"
    assert quarters[-2].label == "Q4 FY2026"
    # Revenue as the filings state it, Q4 as the year less nine months.
    assert quarters[-1].get("revenue") == 75_767e6
    assert quarters[-2].get("revenue") == 303_154e6 - 207_431e6
    assert quarters[3].get("revenue") == 275_235e6 - 189_079e6


def test_each_quarter_carries_its_own_length(cost):
    days = [q.days for q in cost.quarters]
    # 12-week quarters, and the 16-week fourth.
    assert days[-2] == 112 and days[3] == 112
    assert all(80 <= d <= 86 for i, d in enumerate(days) if i not in (3, 7))


def test_a_16_week_quarter_is_not_compared_with_a_12_week_one(cost):
    revenue = next(m for m in cost.metrics if m.key == "revenue")
    # Q1 (12 weeks) against Q4 (16 weeks): no change from last quarter.
    assert revenue.change_qoq is None
    assert "12 weeks" in revenue.note and "16 weeks" in revenue.note
    # Against the same quarter a year before, both 12 weeks: compared.
    assert revenue.change_yoy == pytest.approx(75_767 / 67_307 - 1)
    # A margin does not depend on the length: still compared.
    margin = next(m for m in cost.metrics if m.key == "gross_margin")
    assert margin.change_qoq is not None
    # No finding states a change from last quarter across unequal lengths.
    revenue_finding = next(f for f in cost.findings if f.category == "growth")
    assert "from last quarter" not in revenue_finding.detail
    assert "from a year ago" in revenue_finding.detail


def test_year_over_year_growth_compares_quarters_of_the_same_length(cost):
    q4 = cost.quarters[-2]
    q4_year_before = cost.quarters[3]
    assert q4.get("revenue_growth_yoy") == pytest.approx(q4.get("revenue") / q4_year_before.get("revenue") - 1)


def test_highs_and_lows_are_not_claimed_across_unequal_quarters(cost):
    # The 16-week quarters are the "highest" only because they are longer.
    for metric in cost.metrics:
        if metric.key in ff.LENGTH_DEPENDENT and metric.note:
            assert "Highest" not in metric.note and "Lowest" not in metric.note and "in a row" not in metric.note


def test_unequal_lengths_are_left_alone_for_13_week_filers():
    # A calendar filer's quarters run 90-92 days: still compared.
    assert ff.comparable_lengths(90, 92)
    assert not ff.comparable_lengths(84, 112)
    assert not ff.comparable_lengths(112, 119)   # a 53rd week is 6% more selling days


def test_REGRESSION_a_us_filer_the_reader_cannot_assemble_is_not_called_foreign():
    # Revenue tagged in a 10-K, but only as one year: no quarters to show.
    company = {"facts": {"us-gaap": {"Revenues": {"units": {"USD": [
        {"start": "2025-01-01", "end": "2025-12-31", "val": 1e9, "form": "10-K", "fy": 2025, "fp": "FY",
         "filed": "2026-02-01", "accn": "0000000001-26-000001"},
    ]}}}}}
    with pytest.raises(ff.NoQuarterlyData) as raised:
        ff.analyse(company, "TEST", "0000000001", today=TODAY)
    assert "Foreign filers" not in str(raised.value)
    assert "10-Q / 10-K" in str(raised.value)


def test_a_hole_between_quarters_stops_the_run_rather_than_hiding_a_month():
    # FedEx's change of fiscal year, in miniature: quarters to May, then June
    # reported on its own, then July-September. A 3-month quarter four months
    # after the last one is not "the next quarter".
    def span(start, end, val, fp, filed):
        return {"start": start, "end": end, "val": val, "form": "10-Q", "fy": 2027, "fp": fp,
                "filed": filed, "accn": "0000000001-26-00000" + fp[-1]}
    rows = [
        span("2025-12-01", "2026-02-28", 100.0, "Q3", "2026-03-20"),
        span("2026-03-01", "2026-05-31", 110.0, "Q4", "2026-06-20"),
        span("2026-06-01", "2026-06-30", 40.0, "Q1", "2026-10-20"),
        span("2026-07-01", "2026-09-30", 120.0, "Q2", "2026-10-21"),
    ]
    company = {"facts": {"us-gaap": {"Revenues": {"units": {"USD": rows}}}}}
    with pytest.raises(ff.NoQuarterlyData) as raised:
        ff.analyse(company, "TEST", "0000000001", today=date(2026, 11, 1))
    assert "could not assemble" in str(raised.value)
