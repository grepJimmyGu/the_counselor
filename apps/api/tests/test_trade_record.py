"""Every buy and sale the broker sent has exactly one status (revamp Slice H).

Hand-built ledgers, no broker. Jimmy's first real look at "Your trading"
(2026-12-11) found trades missing from the analysis; each test below is one
of the ways a trade used to fall out with no count. The invariant at the
bottom — the statuses add up to the rows read — runs over every fixture here.
"""

from __future__ import annotations

from datetime import date

import pytest

from app.services.trading_behavior import (
    REASONS, coverage_of, read_record, summarize,
)


def _t(kind, symbol, units, price, day, *, fee=0.0, account="a1", **extra):
    row = {
        "account_id": account, "type": kind, "symbol": symbol,
        "units": units, "price": price, "fee": fee, "trade_date": day,
    }
    row.update(extra)
    return row


_CALL = "AAPL  260116C00200000"
_PUT = "TSLA  260220P00300000"


def _opt(kind, units, price, day, *, ticker=_CALL, symbol="", action=None,
         mini=False, account="a1", fee=0.0):
    """An option row as `snaptrade_service` produces it. `symbol` is empty or
    the underlying — the broker may do either."""
    return {
        "account_id": account, "type": kind, "symbol": symbol,
        "units": units, "price": price, "fee": fee, "trade_date": day,
        "option_ticker": ticker, "option_kind": "CALL", "strike": 200.0,
        "expiry": "2026-01-16", "underlying": "AAPL",
        "is_mini_option": mini, "option_action": action,
    }


# ── R59: the range chooses what is reported, never what is matched ─────────


def test_a_sale_in_the_range_of_shares_bought_before_it_is_counted():
    rows = [
        _t("BUY", "NVDA", 10, 100.0, "2025-03-05"),
        _t("SELL", "NVDA", 10, 130.0, "2026-11-20"),
    ]
    out = summarize(rows, start=date(2026, 11, 11), end=date(2026, 12, 11))
    assert out.round_trips == 1
    assert out.realised_pnl == 300.0
    assert out.unmatched_sells == 0
    # The buy is outside the range, so it is not counted as the range's buy.
    assert out.total_buys == 0 and out.total_sells == 1
    assert out.coverage.trades_read == 1 and out.coverage.counted == 1


def test_a_round_trip_closed_before_the_range_is_not_reported_in_it():
    rows = [
        _t("BUY", "NVDA", 10, 100.0, "2026-01-05"),
        _t("SELL", "NVDA", 10, 130.0, "2026-02-05"),
    ]
    out = summarize(rows, start=date(2026, 11, 1))
    assert out.round_trips == 0
    assert out.coverage.trades_read == 0


def test_before_history_only_when_it_is_true():
    rows = [_t("SELL", "AAPL", 5, 200.0, "2026-03-01")]
    rec = read_record(rows)
    assert rec.rows[0].status == "left_out"
    assert rec.rows[0].reason == "before_history"


# ── R60: an option contract is its own instrument ──────────────────────────


def test_an_option_bought_and_sold_uses_the_contract_multiplier():
    out = summarize([
        _opt("BUY", 2, 3.00, "2026-01-02", action="BUY_TO_OPEN"),
        _opt("SELL", 2, 4.50, "2026-01-09", action="SELL_TO_CLOSE"),
    ])
    assert out.round_trips == 1
    assert out.realised_pnl == pytest.approx(300.0)     # 1.50 × 2 × 100
    assert out.top_symbols_by_pnl[0].symbol == "AAPL260116C00200000"


def test_a_mini_option_multiplies_by_ten():
    out = summarize([
        _opt("BUY", 1, 3.00, "2026-01-02", mini=True),
        _opt("SELL", 1, 4.00, "2026-01-09", mini=True),
    ])
    assert out.realised_pnl == pytest.approx(10.0)


def test_an_option_that_expires_is_a_loss_of_its_premium():
    out = summarize([
        _opt("BUY", 1, 2.50, "2025-12-01", action="BUY_TO_OPEN"),
        _opt("OPTIONEXPIRATION", 1, None, "2026-01-16"),
    ])
    assert out.round_trips == 1
    assert out.realised_pnl == pytest.approx(-250.0)
    assert out.losses == 1
    rec = out.record
    assert [r.status for r in rec.rows] == ["counted", "counted"]


def test_an_expiry_row_with_no_units_closes_everything_open():
    out = summarize([
        _opt("BUY", 3, 1.00, "2025-12-01"),
        _opt("OPTIONEXPIRATION", None, None, "2026-01-16"),
    ])
    assert out.realised_pnl == pytest.approx(-300.0)
    assert out.open_lots == 0


def test_a_short_option_keeps_its_premium_at_expiry():
    out = summarize([
        _opt("SELL", 1, 4.00, "2025-12-01", ticker=_PUT, action="SELL_TO_OPEN"),
        _opt("OPTIONEXPIRATION", 1, None, "2026-02-20", ticker=_PUT),
    ])
    assert out.round_trips == 1
    assert out.realised_pnl == pytest.approx(400.0)
    assert out.unmatched_sells == 0


def test_a_short_option_bought_back():
    out = summarize([
        _opt("SELL", 1, 4.00, "2025-12-01", ticker=_PUT, action="SELL_TO_OPEN"),
        _opt("BUY", 1, 1.50, "2026-01-05", ticker=_PUT, action="BUY_TO_CLOSE"),
    ])
    assert out.round_trips == 1
    assert out.realised_pnl == pytest.approx(250.0)
    assert out.record.round_trips[0].is_short


def test_an_option_sale_with_no_marker_and_nothing_open_opens_a_short():
    out = summarize([
        _opt("SELL", 1, 4.00, "2025-12-01", ticker=_PUT),
        _opt("BUY", 1, 1.00, "2026-01-05", ticker=_PUT),
    ])
    assert out.realised_pnl == pytest.approx(300.0)
    assert out.unmatched_sells == 0


@pytest.mark.parametrize("symbol", ["", "AAPL"])
def test_an_option_row_never_matches_shares(symbol):
    """With `symbol` empty or set to the underlying — either way the broker
    fills it, the contract stays apart from the shares."""
    out = summarize([
        _t("BUY", "AAPL", 100, 190.0, "2026-01-02"),
        _opt("SELL", 1, 5.00, "2026-01-05", symbol=symbol, action="SELL_TO_OPEN"),
        _opt("BUY", 1, 2.00, "2026-01-12", symbol=symbol, action="BUY_TO_CLOSE"),
    ])
    trips = out.record.round_trips
    assert len(trips) == 1 and trips[0].is_option
    assert out.realised_pnl == pytest.approx(300.0)
    shares = [r for r in out.record.rows if not r.is_option][0]
    assert shares.status == "open" and shares.units_matched == 0


def test_exercise_closes_the_option_with_a_reason_and_no_round_trip():
    out = summarize([
        _opt("BUY", 1, 3.00, "2025-12-01"),
        _opt("OPTIONEXERCISE", 1, None, "2026-01-10"),
    ])
    assert out.round_trips == 0
    assert [(r.status, r.reason) for r in out.record.rows] == [
        ("left_out", "exercised_or_assigned"), ("left_out", "exercised_or_assigned"),
    ]
    assert out.open_lots == 0


def test_assignment_closes_the_short_option():
    out = summarize([
        _opt("SELL", 1, 3.00, "2025-12-01", ticker=_PUT, action="SELL_TO_OPEN"),
        _opt("OPTIONASSIGNMENT", 1, None, "2026-02-20", ticker=_PUT),
    ])
    assert out.round_trips == 0
    assert out.open_lots == 0
    assert out.coverage.left_out_by_reason == {"exercised_or_assigned": 2}


# ── long and short shares ──────────────────────────────────────────────────


def test_a_short_stock_sale_and_its_cover():
    out = summarize([
        _t("SELL_SHORT", "GME", 10, 50.0, "2026-01-05"),
        _t("BUY_TO_COVER", "GME", 10, 30.0, "2026-01-20"),
    ])
    assert out.round_trips == 1
    assert out.realised_pnl == 200.0
    assert out.open_lots == 0
    assert out.unmatched_sells == 0


def test_a_plain_stock_sale_is_never_assumed_to_be_a_short():
    out = summarize([
        _t("SELL", "GME", 10, 50.0, "2026-01-05"),
        _t("BUY", "GME", 10, 30.0, "2026-01-20"),
    ])
    assert out.round_trips == 0
    assert out.unmatched_sells == 1
    assert [r.status for r in out.record.rows] == ["left_out", "open"]


def test_a_day_trade_with_no_times_is_matched_buy_first():
    """The broker sends newest first and often a date with no time."""
    out = summarize([
        _t("SELL", "NVDA", 10, 110.0, "2026-01-05"),
        _t("BUY", "NVDA", 10, 100.0, "2026-01-05"),
    ])
    assert out.round_trips == 1 and out.unmatched_sells == 0


# ── shares that arrived without a buy ──────────────────────────────────────


def test_a_reinvested_dividend_is_a_purchase():
    out = summarize([
        _t("REI", "KO", 2, 60.0, "2026-01-15"),
        _t("SELL", "KO", 2, 66.0, "2026-03-15"),
    ])
    assert out.round_trips == 1
    assert out.realised_pnl == 12.0


def test_a_transfer_in_has_no_cost_and_its_sale_is_left_out():
    out = summarize([
        _t("TRANSFER", "MSFT", 10, None, "2026-01-02"),
        _t("SELL", "MSFT", 10, 400.0, "2026-02-02"),
    ])
    assert out.round_trips == 0
    assert out.unmatched_sells == 0           # not "before your history"
    assert [(r.status, r.reason) for r in out.record.rows] == [
        ("left_out", "transfer_no_basis"), ("left_out", "transfer_no_basis"),
    ]


def test_a_transfer_out_uses_up_the_lot_with_its_own_reason():
    out = summarize([
        _t("BUY", "MSFT", 10, 300.0, "2026-01-02"),
        _t("TRANSFER", "MSFT", -10, None, "2026-02-02"),
    ])
    assert out.open_lots == 0
    assert out.coverage.left_out_by_reason == {"transferred_out": 2}


def test_a_partly_matched_sale_is_counted_and_said_to_be_partial():
    out = summarize([
        _t("BUY", "NVDA", 4, 100.0, "2026-01-02"),
        _t("SELL", "NVDA", 10, 120.0, "2026-02-02"),
    ])
    assert out.round_trips == 1 and out.realised_pnl == 80.0
    assert out.unmatched_sells == 1
    assert out.coverage.partly_matched == 1
    assert out.record.rows[1].units_matched == 4


def test_rows_with_no_price_or_units_or_instrument_are_named():
    rec = read_record([
        _t("BUY", "NVDA", 10, None, "2026-01-02"),
        _t("BUY", "NVDA", 0, 100.0, "2026-01-03"),
        _t("BUY", "", 5, 10.0, "2026-01-04"),
    ])
    assert [r.reason for r in rec.rows] == ["no_price", "no_units", "unknown_instrument"]


def test_split_unreconciled_rows_are_counted_as_left_out():
    rows = [_t("BUY", "XYZ", 1, 10.0, "2026-01-02")]
    rec = read_record([], excluded_rows=[(rows[0], "split_unreconciled")])
    assert rec.rows[0].status == "left_out" and rec.rows[0].reason == "split_unreconciled"


def test_cash_rows_are_counted_apart_from_trades():
    cov = coverage_of(read_record([
        {"account_id": "a1", "type": "DIVIDEND", "symbol": "KO", "amount": 4.0,
         "trade_date": "2026-01-15"},
        {"account_id": "a1", "type": "CONTRIBUTION", "amount": 1000.0,
         "trade_date": "2026-01-16"},
        _t("BUY", "KO", 1, 60.0, "2026-01-17"),
    ]))
    assert cov.trades_read == 1 and cov.other_rows == 2


def test_history_start_is_the_first_date_of_any_row():
    rec = read_record([
        {"account_id": "a1", "type": "CONTRIBUTION", "amount": 1000.0,
         "trade_date": "2024-03-03"},
        _t("BUY", "KO", 1, 60.0, "2026-01-17"),
    ])
    assert rec.history_start == date(2024, 3, 3)


# ── review of #440 (planner, 2026-12-11): the cases it ran ─────────────────


def test_REVIEW_an_option_marker_with_no_contract_never_touches_the_shares():
    """Ran on a90e2d6: the option sale was matched to the 100 shares at $150
    and reported a $146 loss. A marker with no contract is an option we
    cannot identify."""
    out = summarize([
        _t("BUY", "AAPL", 100, 150.0, "2026-01-02"),
        _t("BUY", "AAPL", 1, 2.5, "2026-01-05", option_action="BUY_TO_OPEN"),
        _t("SELL", "AAPL", 1, 4.0, "2026-01-09", option_action="SELL_TO_CLOSE"),
    ])
    assert out.round_trips == 0
    assert [(r.status, r.reason) for r in out.record.rows] == [
        ("open", None), ("left_out", "unknown_instrument"), ("left_out", "unknown_instrument"),
    ]
    assert out.record.rows[0].units_matched == 0


@pytest.mark.parametrize("kind", ["OPTIONEXERCISE", "OPTIONASSIGNMENT", "OPTIONEXPIRATION"])
def test_REVIEW_an_option_event_with_no_contract_never_touches_the_shares(kind):
    out = summarize([
        _t("BUY", "AAPL", 100, 150.0, "2026-01-02"),
        _t(kind, "AAPL", 1, None, "2026-01-16"),
    ])
    assert [(r.status, r.reason) for r in out.record.rows] == [
        ("open", None), ("left_out", "unknown_instrument"),
    ]


def test_REVIEW_a_departure_with_no_units_touches_nothing():
    """Ran on a90e2d6: both purchases were used up as transferred out."""
    out = summarize([
        _t("BUY", "MSFT", 50, 300.0, "2026-01-02"),
        _t("BUY", "MSFT", 50, 310.0, "2026-01-03"),
        _t("TRANSFER_OUT", "MSFT", None, None, "2026-02-01"),
    ])
    assert [(r.status, r.reason) for r in out.record.rows] == [
        ("open", None), ("open", None), ("left_out", "no_units"),
    ]
    assert out.open_lots == 2


def test_transfer_direction_is_the_sign_of_units_only():
    """A type named "..._IN" with negative units is shares leaving."""
    out = summarize([
        _t("BUY", "MSFT", 10, 300.0, "2026-01-02"),
        _t("EXTERNAL_ASSET_TRANSFER_IN", "MSFT", -10, None, "2026-02-01"),
    ])
    assert out.record.rows[1].reason == "transferred_out"
    assert out.open_lots == 0


def test_an_undated_sale_is_no_date_and_adds_to_no_range():
    """An undated sale cannot fall in "Jan 1 to Dec 31": it runs after every
    dated row, uses up what is left so nothing later is matched to it, and
    adds nothing to any range's result."""
    out = summarize([
        _t("BUY", "NVDA", 10, 100.0, "2026-01-05"),
        _t("SELL", "NVDA", 10, 120.0, None),
        _t("SELL", "NVDA", 5, 130.0, "2026-03-01"),
    ], start=date(2026, 1, 1), end=date(2026, 12, 31))
    assert out.round_trips == 1                 # the dated sale only
    assert out.realised_pnl == 150.0
    undated = [r for r in out.record.rows if r.when is None][0]
    assert (undated.status, undated.reason, undated.units_matched) == ("left_out", "no_date", 5)
    assert out.open_lots == 0
    assert out.coverage.left_out_by_reason == {"no_date": 1}
    # Listed in every range as left out.
    other = coverage_of(out.record, date(2020, 1, 1), date(2020, 12, 31))
    assert other.left_out_by_reason == {"no_date": 1}
    assert other.trades_read == 1


def test_an_undated_buy_still_matches_first_with_no_holding_days():
    out = summarize([
        _t("BUY", "NVDA", 10, 100.0, None),
        _t("SELL", "NVDA", 10, 120.0, "2026-02-05"),
    ])
    assert out.round_trips == 1 and out.avg_holding_days is None


def test_a_contract_past_expiry_with_no_closing_row_is_expired_no_record():
    rows = [_opt("BUY", 1, 2.0, "2026-01-02")]     # expiry 2026-01-16
    still = read_record(rows, as_of=date(2026, 1, 16))
    assert still.rows[0].status == "open" and still.open_lots == 1
    grace = read_record(rows, as_of=date(2026, 1, 19))   # a weekend's grace for the daily feed
    assert grace.rows[0].status == "open"
    past = read_record(rows, as_of=date(2026, 2, 1))
    assert (past.rows[0].status, past.rows[0].reason) == ("left_out", "expired_no_record")
    assert past.open_lots == 0 and past.round_trips == []     # never closed at zero on a guess
    short = read_record([_opt("SELL", 1, 4.0, "2025-12-01", ticker=_PUT, action="SELL_TO_OPEN")],
                        as_of=date(2026, 6, 1))
    assert short.rows[0].reason == "expired_no_record"
    shares = read_record([_t("BUY", "AAPL", 1, 100.0, "2020-01-02")], as_of=date(2026, 6, 1))
    assert shares.rows[0].status == "open"


def test_an_inferred_option_side_is_counted():
    out = summarize([
        _opt("SELL", 1, 4.00, "2025-12-01", ticker=_PUT),
        _opt("BUY", 1, 1.00, "2026-01-05", ticker=_PUT),
        _opt("BUY", 1, 1.00, "2026-01-06", action="BUY_TO_OPEN"),
    ])
    assert out.coverage.side_inferred == 2


def test_REVIEW_a_contract_whose_only_row_in_range_is_its_expiry_keeps_its_parts():
    """Planner, review of #441: bought in September, expired in November; on
    1M the summary was built from the round trip alone and carried no parts,
    so the phone would print the raw ticker."""
    ticker = "AAPL  261120C00150000"
    rows = [
        {**_opt("BUY", 2, 3.00, "2026-09-01", ticker=ticker, action="BUY_TO_OPEN"),
         "expiry": "2026-11-20", "strike": 150.0},
        {**_opt("OPTIONEXPIRATION", 2, None, "2026-11-20", ticker=ticker),
         "expiry": "2026-11-20", "strike": 150.0},
    ]
    out = summarize(rows, start=date(2026, 11, 11), end=date(2026, 12, 11))
    assert out.round_trips == 1 and out.realised_pnl == pytest.approx(-600.0)
    worst = out.worst_symbols_by_pnl[0]
    assert worst.symbol == "AAPL261120C00150000"
    assert worst.option == {
        "ticker": "AAPL261120C00150000", "kind": "CALL", "strike": 150.0,
        "expiry": "2026-11-20", "underlying": "AAPL", "is_mini": False,
    }


# ── R58: the statuses add up to the rows read, on every fixture ────────────


_FIXTURES = {
    "range": [
        _t("BUY", "NVDA", 10, 100.0, "2025-03-05"),
        _t("SELL", "NVDA", 10, 130.0, "2026-11-20"),
    ],
    "options": [
        _opt("BUY", 2, 3.00, "2026-01-02", action="BUY_TO_OPEN"),
        _opt("SELL", 1, 4.50, "2026-01-09", action="SELL_TO_CLOSE"),
        _opt("OPTIONEXPIRATION", 1, None, "2026-01-16"),
        _opt("SELL", 1, 4.00, "2025-12-01", ticker=_PUT, action="SELL_TO_OPEN"),
        _opt("OPTIONASSIGNMENT", 1, None, "2026-02-20", ticker=_PUT),
        _opt("OPTIONEXERCISE", 1, None, "2026-02-21", ticker="ZZZ   260116C00010000"),
    ],
    "mixed": [
        _t("BUY", "AAPL", 100, 190.0, "2026-01-02"),
        _opt("SELL", 1, 5.00, "2026-01-05", symbol="AAPL", action="SELL_TO_OPEN"),
        _t("SELL_SHORT", "GME", 10, 50.0, "2026-01-05"),
        _t("BUY_TO_COVER", "GME", 4, 30.0, "2026-01-20"),
        _t("REI", "KO", 2, 60.0, "2026-01-15"),
        _t("REI", "KO", 2, None, "2026-02-15"),
        _t("TRANSFER", "MSFT", 10, None, "2026-01-02"),
        _t("SELL", "MSFT", 15, 400.0, "2026-02-02"),
        _t("TRANSFER", "MSFT", -3, None, "2026-02-03"),
        _t("SELL", "AMD", 5, 100.0, "2026-03-01"),
        _t("BUY", "", 5, 10.0, "2026-01-04"),
        _t("BUY", "NVDA", 10, None, None),
        _t("SELL", "NVDA", 0, 100.0, "2026-01-03"),
        {"account_id": "a1", "type": "DIVIDEND", "symbol": "KO", "amount": 4.0,
         "trade_date": "2026-01-15"},
        _t("SELL", "NVDA", 2, 100.0, None),
        _t("BUY", "AAPL", 1, 2.5, "2026-01-05", option_action="BUY_TO_OPEN"),
        _t("TRANSFER_OUT", "MSFT", None, None, "2026-02-01"),
        _opt("BUY", 1, 2.0, "2025-11-02", ticker="QQQ   251121C00500000"),
    ],
    "accounts": [
        _t("BUY", "NVDA", 10, 100.0, "2026-01-05", account="a1"),
        _t("SELL", "NVDA", 10, 120.0, "2026-02-05", account="a2"),
    ],
}


@pytest.mark.parametrize("name", sorted(_FIXTURES))
@pytest.mark.parametrize("window", [
    (None, None), (date(2026, 1, 1), date(2026, 1, 31)), (date(2026, 11, 1), None),
])
def test_the_statuses_add_up_to_the_rows_read(name, window):
    rows = _FIXTURES[name]
    rec = read_record(rows, as_of=date(2026, 12, 11))
    start, end = window
    cov = coverage_of(rec, start, end)
    assert cov.counted + cov.still_open + cov.left_out == cov.trades_read
    assert sum(cov.left_out_by_reason.values()) == cov.left_out
    assert set(cov.left_out_by_reason) <= set(REASONS)
    if window == (None, None):
        # Every row is a trade or a cash row; nothing is dropped unseen.
        assert cov.trades_read + cov.other_rows == len(rows)
    for r in rec.rows:
        assert r.status in ("counted", "open", "left_out")
        assert (r.reason is not None) == (r.status == "left_out")
