"""K5a: remaining performance obligation, and the company's own earnings release.

On the SEC's own data (tests/fixtures, fetched 2026-12-27):
  - company facts with `RevenueRemainingPerformanceObligation` for CRM, MSFT,
    ORCL and NVDA (AAPL and COST tag none);
  - each company's filing list (`sec_submissions_*.json`, trimmed to the
    fields read) and the index page of its latest Item 2.02 8-K
    (`sec_index_*.html`).
No test reaches the live service.
"""
from __future__ import annotations

import asyncio
import inspect
import json
from datetime import date
from pathlib import Path

import pytest

from app.services import earnings_release as er
from app.services import filing_financials as ff
from app.services import sec_company_facts as sec

FIXTURES = Path(__file__).parent / "fixtures"
TODAY = date(2026, 12, 27)
CIKS = {"crm": "0001108524", "msft": "0000789019", "orcl": "0001341439", "nvda_2026q3": "0001045810",
        "aapl": "0000320193", "cost": "0000909832"}


def _facts(name: str) -> dict:
    return json.loads((FIXTURES / f"sec_companyfacts_{name}.json").read_text())


def _analyse(name: str) -> ff.FilingAnalysis:
    return ff.analyse(_facts(name), name.split("_")[0].upper(), CIKS[name], today=TODAY)


def _metric(analysis: ff.FilingAnalysis, key: str):
    return next((m for m in analysis.metrics if m.key == key), None)


# ── RPO from company facts ───────────────────────────────────────────────────

@pytest.mark.parametrize("name,end,billions", [
    ("crm", date(2026, 10, 31), 65.3),
    ("msft", date(2026, 9, 30), 683.0),
    ("orcl", date(2026, 11, 30), 638.0),
    ("nvda_2026q3", date(2026, 10, 25), 3.9),
])
def test_rpo_is_read_per_quarter_with_its_date(name, end, billions):
    analysis = _analyse(name)
    latest = analysis.quarters[-1]
    assert latest.period_end == end
    assert latest.get("remaining_performance_obligation") / 1e9 == pytest.approx(billions, abs=0.05)
    metric = _metric(analysis, "remaining_performance_obligation")
    assert metric.group == "Balance sheet" and metric.unit == "usd"
    year_ago = analysis.quarters[-5].get("remaining_performance_obligation")
    assert metric.change_yoy == pytest.approx(latest.get("remaining_performance_obligation") / year_ago - 1)


def test_rpo_as_a_multiple_of_a_year_of_revenue_at_the_quarters_rate():
    latest = _analyse("orcl").quarters[-1]
    year = latest.get("revenue") * 365 / latest.days
    assert latest.get("rpo_to_revenue") == pytest.approx(latest.get("remaining_performance_obligation") / year)
    assert _metric(_analyse("orcl"), "rpo_to_revenue").unit == "ratio"


@pytest.mark.parametrize("name", ["aapl", "cost"])
def test_a_company_that_tags_no_rpo_shows_none_and_claims_nothing(name):
    analysis = _analyse(name)
    assert all(q.get("remaining_performance_obligation") is None for q in analysis.quarters)
    assert _metric(analysis, "remaining_performance_obligation") is None
    assert _metric(analysis, "rpo_to_revenue") is None
    assert "rpo_to_revenue" not in {f.key for f in ff.rank_unusual(analysis.quarters)}


def test_nvidias_rpo_is_shown_and_does_not_lead():
    # $3.9B against $370B of assets: under K1's 2% materiality floor.
    analysis = _analyse("nvda_2026q3")
    assert _metric(analysis, "remaining_performance_obligation").latest == pytest.approx(3.9e9, rel=0.02)
    assert "rpo_to_revenue" not in {f.key for f in ff.rank_unusual(analysis.quarters)}
    assert analysis.lead.key == "days_sales_outstanding"


def test_k1_leads_are_unchanged_by_the_rpo_candidate():
    assert _analyse("crm").lead.key == "net_cash"
    assert _analyse("msft").lead.key == "capital_expenditure_share"
    assert _analyse("orcl").lead.key == "free_cash_flow_margin"
    assert _analyse("cost").lead is None


def _with_rpo(name: str, keep) -> dict:
    """A company's facts with its RPO facts filtered by `keep(fact)`."""
    facts = _facts(name)
    units = facts["facts"]["us-gaap"]["RevenueRemainingPerformanceObligation"]["units"]
    units["USD"] = [f for f in units["USD"] if keep(f)]
    return facts


def test_a_missing_quarter_is_missing_never_zero():
    gone = "2026-04-30"
    facts = _with_rpo("crm", lambda f: f["end"] != gone)
    analysis = ff.analyse(facts, "CRM", CIKS["crm"], today=TODAY)
    by_end = {q.period_end.isoformat(): q for q in analysis.quarters}
    assert by_end[gone].get("remaining_performance_obligation") is None
    assert by_end[gone].get("rpo_to_revenue") is None
    assert by_end["2026-07-31"].get("remaining_performance_obligation") > 0


def test_a_company_tagging_rpo_only_in_its_10_k_is_not_ranked():
    facts = _with_rpo("crm", lambda f: f["form"] == "10-K" and f["fp"] == "FY" and f["end"].endswith("-01-31"))
    analysis = ff.analyse(facts, "CRM", CIKS["crm"], today=TODAY)
    known = [q.get("remaining_performance_obligation") for q in analysis.quarters if q.get("remaining_performance_obligation")]
    assert 1 <= len(known) <= 3
    # K1's minimum of known prior quarters (6) is not met, so no candidate.
    assert "rpo_to_revenue" not in {f.key for f in ff.rank_unusual(analysis.quarters)}


def test_an_rpo_multiple_far_from_its_history_leads_under_k1s_own_rules():
    """Synthetic: everything flat, then RPO doubles against revenue."""
    from tests.test_filing_unusual import company

    revenue = lambda i: 10e9 * 1.08 ** i
    quarters = company(remaining_performance_obligation=lambda i: revenue(i) * 4 * (1.5 if i < 8 else 3.0))
    lead, _, _ = ff.pick_unusual(quarters)
    assert lead.key == "rpo_to_revenue"
    assert lead.sentence.startswith("Remaining performance obligation was ")
    assert "times a year of revenue at the quarter's rate" in lead.sentence
    assert lead.gap == "up 1.50 years of revenue from a year earlier"


def test_the_rpo_multiple_is_not_compared_with_a_year_earlier_quarter_of_another_length():
    from tests.test_filing_unusual import company

    days = [84, 84, 84, 84, 112, 84, 84, 84, 84]
    revenue = lambda i: 10e9 * days[i] / 91
    quarters = company(days=days, revenue=revenue,
                       remaining_performance_obligation=lambda i: 40e9 * (1.0 if i < 8 else 3.0))
    assert "rpo_to_revenue" not in {f.key for f in ff.rank_unusual(quarters)}


# ── The earnings release, from the filing list and the filing's index ───────

def _subs(t: str) -> dict:
    return json.loads((FIXTURES / f"sec_submissions_{t}.json").read_text())


def _index(t: str) -> str:
    return (FIXTURES / f"sec_index_{t}.html").read_text()


@pytest.mark.parametrize("t,fixture,filed,days,exhibit", [
    ("crm", "crm", date(2026, 12, 2), 1, "crm-q3fy27xexhibit991.htm"),
    ("nvda", "nvda_2026q3", date(2026, 11, 17), 22, "q3fy27pr.htm"),
    ("cost", "cost", date(2026, 12, 10), 6, "costex9918-k121026.htm"),
    ("msft", "msft", date(2026, 10, 28), 0, "msft-ex99_1.htm"),
    ("orcl", "orcl", date(2026, 12, 14), 1, "orcl-ex99_1.htm"),
])
def test_the_release_is_the_item_2_02_8k_before_or_on_the_reports_day(t, fixture, filed, days, exhibit):
    analysis = _analyse(fixture)
    latest = analysis.quarters[-1]
    filing = er.find_release_filing(_subs(t), latest)
    assert filing["filed"] == filed
    release = er.build_release(CIKS[fixture], filing, latest, _index(t))
    assert release.exhibit_found and release.url.endswith("/" + exhibit)
    assert release.url.startswith(f"https://www.sec.gov/Archives/edgar/data/{int(CIKS[fixture])}/")
    assert release.days_before_report == days and release.report_filed == latest.filed
    assert release.filed <= latest.filed


def test_a_company_with_no_item_2_02_filing_has_no_release():
    subs = _subs("crm")
    recent = subs["filings"]["recent"]
    recent["items"] = [i.replace("2.02", "7.01") for i in recent["items"]]
    assert er.find_release_filing(subs, _analyse("crm").quarters[-1]) is None


def test_an_8k_filed_after_the_report_or_before_the_quarter_ended_is_not_the_release():
    latest = _analyse("crm").quarters[-1]
    subs = _subs("crm")
    recent = subs["filings"]["recent"]
    keep = [i for i, d in enumerate(recent["filingDate"]) if d != "2026-12-02"]
    for k in recent:
        recent[k] = [recent[k][i] for i in keep]
    # The 2.02 of 2026-08-26 is the previous quarter's: before 2026-10-31.
    assert er.find_release_filing(subs, latest) is None


def test_an_unreadable_index_links_the_filing_and_says_the_exhibit_was_not_found():
    latest = _analyse("crm").quarters[-1]
    filing = er.find_release_filing(_subs("crm"), latest)
    release = er.build_release(CIKS["crm"], filing, latest, None)
    assert not release.exhibit_found
    assert release.url == ("https://www.sec.gov/Archives/edgar/data/1108524/000110852426000258/"
                           "0001108524-26-000258-index.html")


# ── The route: release attached, cached, read-only ──────────────────────────

@pytest.fixture
def stub(monkeypatch):
    calls = []

    async def fake_json(url: str):
        calls.append(url)
        if url.endswith("company_tickers.json"):
            return {"0": {"cik_str": 1108524, "ticker": "CRM", "title": "Salesforce"}}
        if "companyfacts" in url:
            return _facts("crm")
        if "submissions" in url:
            return _subs("crm")
        return None

    async def fake_text(url: str):
        calls.append(url)
        return _index("crm") if url.endswith("-index.html") else None

    monkeypatch.setattr(sec, "_get_json", fake_json)
    monkeypatch.setattr(sec, "_get_text", fake_text)
    monkeypatch.setattr(sec, "_tickers", {})
    monkeypatch.setattr(sec, "_analyses", {})
    monkeypatch.setattr(sec, "_no_data", {})
    monkeypatch.setattr(ff, "MAX_LATEST_AGE_DAYS", 10_000)
    return calls


def test_the_route_returns_the_release_and_rpo_and_caches_both(stub):
    from app.api.routes.filings import get_company_filings

    response = asyncio.run(get_company_filings("crm"))
    assert response.release.filed == "2026-12-02" and response.release.days_before_report == 1
    assert response.release.url.endswith("crm-q3fy27xexhibit991.htm") and response.release.exhibit_found
    assert response.release.report_form == "10-Q" and response.release_unavailable is None
    assert response.latest.values["remaining_performance_obligation"] == pytest.approx(65.3e9, rel=0.01)
    assert len(stub) == 4        # tickers, facts, filing list, filing index
    asyncio.run(get_company_filings("CRM"))
    assert len(stub) == 4, "the second call must be served from cache"


def test_the_filing_list_unreachable_leaves_the_analysis_whole(stub, monkeypatch):
    from app.api.routes.filings import get_company_filings

    async def down(url: str):
        if "submissions" in url:
            raise sec.SecUnavailable("down")
        if url.endswith("company_tickers.json"):
            return {"0": {"cik_str": 1108524, "ticker": "CRM", "title": "Salesforce"}}
        return _facts("crm")

    monkeypatch.setattr(sec, "_get_json", down)
    response = asyncio.run(get_company_filings("crm"))
    assert response.release is None and response.release_unavailable == er.NO_FILING_LIST
    assert response.lead is not None


def test_the_route_stays_read_only():
    """No database session, so nothing can be written, and the release text
    is never fetched: only the filing list and the filing's index."""
    from app.api.routes.filings import get_company_filings

    assert list(inspect.signature(get_company_filings).parameters) == ["symbol"]
    source = inspect.getsource(sec) + inspect.getsource(er)
    assert "SessionLocal" not in source and "db.add" not in source
    assert source.count("_get_text(") == 2      # its definition and the one index fetch
