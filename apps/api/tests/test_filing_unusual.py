"""The filings finding (Slice K1): the one fact furthest from the company's own history.

Two kinds of test:

  - Synthetic quarters, one rule each: growth is ordinary, a season does not
    win, a longer quarter does not win, the materiality floor, the "nothing
    unusual" case, events said with their size, determinism.
  - The SEC's own company facts for five companies (tests/fixtures/,
    trimmed to the tags the reader uses and periods ending from September
    2023, fetched 2026-12-27; Costco's is the one #454 added). Each pins the
    lead. The planner picked these facts by hand on 2026-12-27; the score
    was not tuned per company.
"""
from __future__ import annotations

import json
import random
from datetime import date, timedelta
from pathlib import Path
from typing import Callable, Optional

import pytest

from app.api.routes.filings import to_response
from app.services import filing_financials as ff

FIXTURES = Path(__file__).parent / "fixtures"
TODAY = date(2026, 12, 27)


def _facts(name: str) -> dict:
    return json.loads((FIXTURES / f"sec_companyfacts_{name}.json").read_text())


# ── Synthetic quarters ───────────────────────────────────────────────────────

Series = Callable[[int], Optional[float]]


def company(days: Optional[list[int]] = None, **override: Series) -> list[ff.Quarter]:
    """Nine quarters of a plain company whose every ratio is constant.

    Revenue grows 8% a quarter; every other line is a fixed share of it, so
    nothing but growth happens. `override` replaces a line by quarter index."""
    days = days or [91] * 9
    base: dict[str, Series] = {
        "revenue": lambda i: 10e9 * 1.08 ** i * days[i] / 91,
    }
    revenue = base["revenue"]
    base.update({
        "cost_of_revenue": lambda i: 0.6 * revenue(i),
        "operating_income": lambda i: 0.2 * revenue(i),
        "net_income": lambda i: 0.15 * revenue(i),
        "research_and_development": lambda i: 0.1 * revenue(i),
        "selling_general_admin": lambda i: 0.1 * revenue(i),
        "operating_cash_flow": lambda i: 0.2 * revenue(i),
        "capital_expenditure": lambda i: 0.05 * revenue(i),
        "buybacks": lambda i: 0.03 * revenue(i),
        "dividends": lambda i: 0.01 * revenue(i),
        "stock_compensation": lambda i: 0.02 * revenue(i),
        "diluted_shares": lambda i: 1e9,
        "receivables": lambda i: revenue(i) * 0.5 * 91 / days[i],
        "inventory": lambda i: 0.6 * revenue(i) * 0.4 * 91 / days[i],
        "cash": lambda i: 4 * 10e9 * 1.08 ** i,
        "term_debt": lambda i: 2 * 10e9 * 1.08 ** i,
        "total_assets": lambda i: 16 * 10e9 * 1.08 ** i,
    })
    base.update(override)
    quarters = []
    end = date(2024, 9, 30)
    for i in range(9):
        end = end + timedelta(days=days[i]) if i else end
        q = ff.Quarter(period_end=end, label=f"Q{i % 4 + 1} FY{2025 + i // 4}", fiscal_year=2025 + i // 4,
                       fiscal_period=f"Q{i % 4 + 1}", form="10-Q", filed=end + timedelta(days=30),
                       filing_url=f"https://www.sec.gov/x/{i}", days=days[i],
                       values={key: fn(i) for key, fn in base.items()})
        ff._derive(q)
        quarters.append(q)
    return quarters


def test_a_company_that_only_grows_has_nothing_unusual():
    lead, also, nothing = ff.pick_unusual(company())
    assert lead is None and also == []
    assert nothing == "Nothing in the latest quarter is far from its last eight."


def test_revenue_and_other_levels_are_never_candidates():
    keys = {candidate.key for candidate in ff._CANDIDATES}
    assert not keys & {"revenue", "net_income", "receivables", "inventory", "cash_and_investments", "operating_expenses"}
    assert not keys & ff.LENGTH_DEPENDENT


def test_a_steady_trend_in_a_ratio_is_ordinary():
    # Gross margin up one point every quarter: the latest is the highest of
    # nine, but a straight line scores 4/7 + 1/7 = 0.71, under the cut-off.
    quarters = company(cost_of_revenue=lambda i: (0.6 - 0.01 * i) * 10e9 * 1.08 ** i)
    ranked = {fact.key: fact for fact in ff.rank_unusual(quarters)}
    assert ranked["gross_margin"].extreme == "highest"
    assert ranked["gross_margin"].score == pytest.approx(5 / 7, abs=0.001)
    assert ff.pick_unusual(quarters)[0] is None


def test_a_season_does_not_win():
    # Every fourth quarter (indexes 0, 4, 8) collects slowly and earns a fat
    # margin. Against the quarter before, the latest would stand far out;
    # against the same quarter a year earlier it is ordinary.
    seasonal = {0, 4, 8}
    revenue = lambda i: 10e9 * 1.08 ** i
    quarters = company(
        receivables=lambda i: revenue(i) * (1.2 if i in seasonal else 0.5),
        operating_income=lambda i: revenue(i) * (0.35 if i in seasonal else 0.2),
    )
    assert quarters[-1].get("days_sales_outstanding") - quarters[-2].get("days_sales_outstanding") > 60
    lead, _, nothing = ff.pick_unusual(quarters)
    assert lead is None and nothing


def test_a_longer_quarter_does_not_win():
    # Costco's year: 12, 12, 12 and 16 weeks, the latest a 16-week quarter.
    # Revenue, profit and capital spending are the largest of nine because
    # the quarter is longer; nothing about that is unusual.
    days = [112, 84, 84, 84, 112, 84, 84, 84, 112]
    quarters = company(days=days)
    assert quarters[-1].get("revenue") == max(q.get("revenue") for q in quarters)
    lead, _, nothing = ff.pick_unusual(quarters)
    assert lead is None and nothing


def test_flow_ratios_are_not_compared_with_a_year_earlier_quarter_of_another_length():
    days = [84, 84, 84, 84, 112, 84, 84, 84, 84]   # the year-earlier quarter is 16 weeks, the latest 12
    quarters = company(days=days)
    keys = {fact.key for fact in ff.rank_unusual(quarters)}
    assert not keys & {c.key for c in ff._CANDIDATES if c.flow}


def test_a_tiny_line_that_doubled_does_not_lead():
    revenue = lambda i: 10e9 * 1.08 ** i
    # Inventory at 0.3% of total assets: days of inventory double in the
    # latest quarter, but the line is too small to lead.
    tiny = company(inventory=lambda i: revenue(i) * 0.6 * (0.02 if i < 8 else 0.05))
    assert tiny[-1].get("days_inventory") > 2 * tiny[-5].get("days_inventory")
    assert "days_inventory" not in {fact.key for fact in ff.rank_unusual(tiny)}
    assert ff.pick_unusual(tiny)[0] is None
    # The same jump in a material inventory leads.
    big = company(inventory=lambda i: revenue(i) * 0.6 * (0.4 if i < 8 else 1.0))
    lead = ff.pick_unusual(big)[0]
    assert lead is not None and lead.key == "days_inventory"


def test_new_debt_in_the_quarter_is_said_as_an_event_with_its_size():
    quarters = company(term_debt=lambda i: 20e9 if i < 8 else 50e9)
    lead, also, _ = ff.pick_unusual(quarters)
    assert lead.event is True
    assert lead.key in {"debt", "net_cash"}
    assert "Debt rose $30.0B in the quarter." in lead.sentence
    # Debt and net cash are one fact: never both.
    assert not ({"debt", "net_cash"} <= {lead.key} | {fact.key for fact in also})


def test_a_one_quarter_buyback_is_said_as_an_event_with_its_size():
    revenue = lambda i: 10e9 * 1.08 ** i
    quarters = company(buybacks=lambda i: 0.03 * revenue(i) if i < 8 else 2.0 * revenue(i))
    lead = ff.pick_unusual(quarters)[0]
    assert lead.key == "buybacks" and lead.event is True
    assert lead.sentence.startswith(f"{ff._money(2.0 * revenue(8))} of stock was bought back in the quarter to ")


def test_the_sentence_states_facts_and_dates_only():
    banned = ("concern", "strong", "weak", "red flag", "because", "will ", "expect", "should", "risk")
    for name, cik in COMPANIES.items():
        analysis = ff.analyse(_facts(name), name, cik, today=TODAY)
        for fact in ff.rank_unusual(analysis.quarters):
            text = fact.sentence.lower()
            assert not any(word in text for word in banned), fact.sentence
            assert str(fact.period_end.year) in fact.sentence


def test_the_same_facts_give_the_same_lead():
    facts = _facts("nvda_2026q3")
    first = ff.analyse(facts, "NVDA", "0001045810", today=TODAY)
    shuffled = json.loads(json.dumps(facts))
    rng = random.Random(7)
    for tag in shuffled["facts"]["us-gaap"].values():
        for rows in tag["units"].values():
            rng.shuffle(rows)
    second = ff.analyse(shuffled, "NVDA", "0001045810", today=TODAY)
    assert first.lead == second.lead
    assert first.also_unusual == second.also_unusual
    assert ff.rank_unusual(first.quarters) == ff.rank_unusual(second.quarters)


def test_too_little_history_gives_no_lead_and_no_claim():
    assert ff.pick_unusual(company()[:4]) == (None, [], None)


# ── Real filings: one lead per company ───────────────────────────────────────

COMPANIES = {
    "crm": "0001108524", "nvda_2026q3": "0001045810", "aapl": "0000320193",
    "msft": "0000789019", "cost": "0000909832",
}


def _analyse(name: str) -> ff.FilingAnalysis:
    return ff.analyse(_facts(name), name.split("_")[0].upper(), COMPANIES[name], today=TODAY)


def test_salesforce_leads_with_cash_less_debt_against_a_year_earlier():
    analysis = _analyse("crm")
    assert analysis.quarters[-1].period_end == date(2026, 10, 31)
    assert analysis.lead.key == "net_cash"
    assert analysis.lead.sentence == (
        "Cash less debt was \u2212$32.0B at Oct 31, 2026, the lowest of the last nine quarters; "
        "a year earlier it was +$2.9B. Debt was $39.3B, against $8.4B a year earlier."
    )
    assert analysis.lead.form == "10-Q" and analysis.lead.filing_url
    also = {fact.key: fact for fact in analysis.also_unusual}
    assert also["diluted_shares"].gap == "13.6% fewer than a year earlier"
    # The April-quarter buyback is not the latest quarter, so it does not lead now.
    assert "buybacks" not in {analysis.lead.key} | set(also)


def test_salesforce_in_june_2026_led_with_the_debt_and_the_buyback_as_events():
    facts = _facts("crm")
    for tag in facts["facts"]["us-gaap"].values():
        for unit in tag["units"]:
            tag["units"][unit] = [row for row in tag["units"][unit] if row["filed"] <= "2026-06-15"]
    analysis = ff.analyse(facts, "CRM", COMPANIES["crm"], today=date(2026, 6, 30))
    assert analysis.quarters[-1].period_end == date(2026, 4, 30)
    assert analysis.lead.key == "debt" and analysis.lead.event
    assert analysis.lead.sentence.endswith("Debt rose $24.8B in the quarter.")
    buyback = analysis.also_unusual[0]
    assert buyback.key == "buybacks" and buyback.event
    assert buyback.sentence.startswith("$27.2B of stock was bought back in the quarter to Apr 30, 2026")


def test_nvidia_leads_with_days_to_collect():
    analysis = _analyse("nvda_2026q3")
    assert analysis.quarters[-1].period_end == date(2026, 10, 25)
    assert analysis.lead.key == "days_sales_outstanding"
    assert analysis.lead.sentence == (
        "Receivables were 63.7 days of sales at Oct 25, 2026, the highest of the last nine quarters; "
        "a year earlier they were 53.3."
    )
    net_cash = analysis.also_unusual[0]
    assert net_cash.key == "net_cash"
    assert "Debt was $32.4B, against $8.5B a year earlier." in net_cash.sentence


def test_apple_leads_with_days_of_inventory():
    analysis = _analyse("aapl")
    assert analysis.quarters[-1].period_end == date(2026, 9, 26)
    assert analysis.lead.key == "days_inventory"
    assert analysis.lead.sentence == (
        "Inventory was 22.2 days of cost of sales at Sep 26, 2026, the highest of the last nine quarters; "
        "a year earlier it was 9.6."
    )


def test_microsoft_leads_with_capital_spending_as_a_share_of_revenue():
    analysis = _analyse("msft")
    assert analysis.quarters[-1].period_end == date(2026, 9, 30)
    assert analysis.lead.key == "capital_expenditure_share"
    assert analysis.lead.sentence == (
        "Capital spending was 42.7% of revenue in the quarter to Sep 30, 2026, the highest of the last nine quarters; "
        "in the same quarter a year earlier it was 25.0%."
    )
    assert analysis.lead.gap == "up 17.7 points from a year earlier"


def test_costco_has_nothing_far_from_its_history_and_nothing_from_its_16_week_quarter():
    analysis = _analyse("cost")
    assert analysis.quarters[-1].period_end == date(2026, 11, 22)
    assert analysis.lead is None and analysis.also_unusual == []
    assert analysis.nothing_unusual == "Nothing in the latest quarter is far from its last eight."
    top = ff.rank_unusual(analysis.quarters)[0]
    assert top.score < ff.ALSO_UNUSUAL_CUTOFF


def test_the_route_returns_the_lead_with_its_filing():
    response = to_response(_analyse("msft")).model_dump()
    lead = response["lead"]
    assert lead["period_end"] == "2026-09-30" and lead["compared_period_end"] == "2025-09-30"
    assert lead["filed"] == "2026-10-28" and lead["form"] == "10-Q"
    assert lead["filing_url"].startswith("https://www.sec.gov/Archives/edgar/data/789019/")
    assert response["nothing_unusual"] is None
    assert len(response["also_unusual"]) <= ff.ALSO_UNUSUAL_MAX
    # Existing fields untouched.
    assert response["findings"] and response["metrics"]
    costco = to_response(_analyse("cost")).model_dump()
    assert costco["lead"] is None and costco["also_unusual"] == []
    assert costco["nothing_unusual"].startswith("Nothing in the latest quarter")


# ── Review of #458 (planner, 2026-12-27): five faults found on 41 companies ──


def _ranked_keys(quarters):
    return {fact.key: fact for fact in ff.rank_unusual(quarters)}


def test_a_ratio_over_a_near_zero_net_income_is_not_a_candidate():
    # Johnson & Johnson, quarter to 2026-09-27: net margin 0.8%, so operating
    # cash flow came to 36.76 times net income and led at 26.58, above the
    # real fact (the margin). Net income under 5% of revenue: not a candidate.
    revenue = lambda i: 10e9 * 1.08 ** i
    quarters = company(net_income=lambda i: revenue(i) * (0.15 if i < 8 else 0.008))
    ranked = _ranked_keys(quarters)
    assert "cash_conversion" not in ranked
    assert ff.pick_unusual(quarters)[0].key == "net_margin"


def test_a_margin_with_one_one_off_quarter_in_its_history_still_breaks():
    # J&J's shape: one prior quarter at 50% (a one-off gain) stretched the
    # range so far that a fall to 0.8% scored 0.83. That quarter is left out
    # of the range, being further beyond the rest than their whole range,
    # with its neighbours back within it.
    revenue = lambda i: 10e9 * 1.08 ** i
    margins = [0.12, 0.15, 0.50, 0.23, 0.215, 0.21, 0.22, 0.22, 0.008]
    quarters = company(net_income=lambda i: revenue(i) * margins[i])
    lead = ff.pick_unusual(quarters)[0]
    assert lead.key == "net_margin" and lead.score > 2


def test_a_new_level_the_latest_quarter_follows_is_not_a_one_off():
    # Chevron's shape: 18.0% then 15.2%. The quarter before is not an event
    # because the latest followed it there; it stays in the range.
    revenue = lambda i: 10e9 * 1.08 ** i
    margins = [0.09, 0.07, 0.076, 0.056, 0.073, 0.061, 0.046, 0.18, 0.152]
    assert ff._one_event(margins, 0.05) is None
    quarters = company(net_income=lambda i: revenue(i) * margins[i])
    assert _ranked_keys(quarters)["net_margin"].score < ff.UNUSUAL_CUTOFF


def test_a_one_off_in_the_year_earlier_quarter_is_no_reference():
    # Meta and Oracle: the year-earlier quarter itself was the one-off (a tax
    # charge, a gain). A gap from it says nothing, so the figure is not ranked.
    revenue = lambda i: 10e9 * 1.08 ** i
    margins = [0.39, 0.43, 0.39, 0.39, 0.05, 0.38, 0.40, 0.39, 0.38]
    quarters = company(net_income=lambda i: revenue(i) * margins[i])
    assert ff._one_event(margins, 0.05) == 4
    assert "net_margin" not in _ranked_keys(quarters)
    assert "cash_conversion" not in _ranked_keys(quarters)


def test_a_routine_share_count_change_is_not_a_candidate():
    # Disney led with "4.2% fewer than a year earlier". Under 5% is routine.
    quarters = company(diluted_shares=lambda i: 1e9 * (1 - 0.0105 * i))
    assert quarters[-1].get("diluted_shares") / quarters[-5].get("diluted_shares") - 1 > -0.05
    assert "diluted_shares" not in _ranked_keys(quarters)
    assert ff.pick_unusual(quarters)[0] is None


def test_a_large_share_count_change_still_appears_but_does_not_outrank_a_cash_collapse():
    # Intel's +17.1% still appears; a 6% move with a 10%-of-count floor does
    # not outrank free cash flow falling far below its history (Oracle).
    big = company(diluted_shares=lambda i: 1e9 * (1.0 if i < 5 else 1.171))
    assert _ranked_keys(big)["diluted_shares"].score >= ff.ALSO_UNUSUAL_CUTOFF
    revenue = lambda i: 10e9 * 1.08 ** i
    both = company(
        diluted_shares=lambda i: 1e9 * (1.0 if i < 8 else 1.06),
        capital_expenditure=lambda i: revenue(i) * (0.05 if i < 8 else 0.9),
    )
    ranked = ff.rank_unusual(both)
    assert ranked[0].key in {"free_cash_flow_margin", "capital_expenditure_share"}
    shares = _ranked_keys(both)["diluted_shares"]
    assert shares.score < ranked[0].score


def test_a_small_move_in_a_steady_margin_does_not_outrank_a_large_move_in_a_varied_one():
    # Meta: gross margin 79.3% against 82.0% (held within 0.7 points for two
    # years) led over operating margin 20.1% against 40.1%. With a 5-point
    # floor the operating margin leads.
    revenue = lambda i: 10e9 * 1.08 ** i
    gross = [0.818, 0.817, 0.821, 0.821, 0.820, 0.818, 0.819, 0.814, 0.793]
    operating = [0.427, 0.483, 0.415, 0.430, 0.401, 0.413, 0.406, 0.309, 0.201]
    quarters = company(
        cost_of_revenue=lambda i: revenue(i) * (1 - gross[i]),
        operating_income=lambda i: revenue(i) * operating[i],
    )
    lead = ff.pick_unusual(quarters)[0]
    assert lead.key == "operating_margin"
    assert _ranked_keys(quarters)["gross_margin"].score < lead.score


def test_a_quiet_buyback_quarter_is_not_a_candidate():
    # Buybacks are lumpy: none this quarter against a busy one a year ago is
    # not a break. Only a record quarter (a spike) is.
    revenue = lambda i: 10e9 * 1.08 ** i
    quarters = company(buybacks=lambda i: 0.0 if i == 8 else (0.4 if i == 4 else 0.03) * revenue(i))
    assert "buybacks" not in _ranked_keys(quarters)


def test_sentences_use_the_apps_date_style_and_one_minus_sign():
    revenue = lambda i: 10e9 * 1.08 ** i
    quarters = company(capital_expenditure=lambda i: revenue(i) * (0.05 if i < 8 else 0.9))
    fact = _ranked_keys(quarters)["free_cash_flow_margin"]
    when = quarters[-1].period_end
    assert f"{when.strftime('%b')} {when.day}, {when.year}" in fact.sentence
    assert "\u2212" in fact.sentence and "-" not in fact.sentence


def test_johnson_and_johnson_shaped_real_numbers_lead_with_the_margin():
    # J&J's reported net margins and cash flows, quarter to 2026-09-27, as
    # the live SEC data gave them on 2026-12-27 (rounded): the margin leads.
    revenue = lambda i: 22e9
    margins = [0.120, 0.152, 0.502, 0.233, 0.215, 0.208, 0.218, 0.219, 0.008]
    quarters = company(
        revenue=revenue, net_income=lambda i: revenue(i) * margins[i],
        operating_cash_flow=lambda i: revenue(i) * (0.29 if i == 8 else 0.25),
    )
    lead = ff.pick_unusual(quarters)[0]
    assert lead.key == "net_margin"
    assert lead.sentence.startswith("Net margin was 0.8% in the quarter to ")
