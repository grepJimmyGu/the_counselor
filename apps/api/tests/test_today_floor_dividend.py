"""Today's ratio: a floor on the normal day, and the ex-dividend day.

Symptom (2026-12-11, Jimmy): "on homepage, SGOV always shows as the biggest
improvement". Production `/api/today/moves`: SGOV moved +0.050% against a
normal day of 0.022% (2.2 cents on $100), ratio 2.24, above AAPL, KO and NVDA.
Cause: `build_moves` divided by any normal day, however small, so one cent of
a Treasury-bill fund's price read as half a day. Fix: no ratio under
`MIN_RANGE_PCT`, with `range_below_floor` and a reason, sorted after every
rated row.

Second cause, from the code: the quote's previous close is raw while the
normal day is adjusted, so an ex-dividend session read the payout as a fall.
Fix: once that session's bar is stored with its dividend, the ratio is
measured with it added back; move_pct stays the price's own move, as every
other screen shows it.
"""

from datetime import date, datetime, timedelta, timezone
from types import SimpleNamespace

from app.services import today_service as svc

SESSION = date(2026, 12, 11)
AS_OF = datetime(2026, 12, 11, 21, 0, tzinfo=timezone.utc)   # 4 pm New York


def bars(close: float, range_pct: float, last_day: date = SESSION, dividend: float = 0.0):
    """15 completed sessions ending `last_day`, each with the same high–low
    span, so the average true range is exactly close × range_pct."""
    span = close * range_pct
    days = [last_day - timedelta(days=14 - i) for i in range(15)]
    out = []
    for i, day in enumerate(days):
        div = dividend if i == len(days) - 1 else 0.0
        out.append(svc.Bar(day, close + span / 2, close - span / 2, close,
                           close + span / 2, close - span / 2, close, 1_000_000.0, div))
    return out


def quote(price: float, change: float):
    return SimpleNamespace(price=price, change=change, as_of=AS_OF.timestamp(), checked_at=AS_OF.timestamp())


def moves(**symbols):
    """symbols: name=(bars, quote)."""
    names = list(symbols)
    return {m.symbol: m for m in svc.build_moves(
        names, {k: v[0] for k, v in symbols.items()}, {k: v[1] for k, v in symbols.items()}, SESSION)}


def test_REGRESSION_a_two_cent_normal_day_gets_no_ratio():
    out = moves(SGOV=(bars(100.55, 0.00022), quote(100.60, 0.05)))["SGOV"]
    assert out.ratio is None
    assert out.range_below_floor is True
    assert out.move_pct is not None and abs(out.move_pct - 0.05 / 100.55) < 1e-12
    assert out.range_pct is not None and abs(out.range_pct - 0.00022) < 1e-9
    assert out.reason == "Its normal day is under 0.10% of its price, too small to measure today's move against."


def test_an_ordinary_normal_day_is_still_rated():
    out = moves(KO=(bars(70.0, 0.008), quote(70.7, 0.7)))["KO"]
    assert out.range_below_floor is False and out.reason is None
    assert abs(out.ratio - (0.7 / 70.0) / 0.008) < 1e-9


def test_a_short_treasury_fund_like_shy_is_still_rated():
    # SHY's normal day on production, 2026-12-12: 0.207%.
    out = moves(SHY=(bars(82.0, 0.00207), quote(82.11, 0.11)))["SHY"]
    assert out.range_below_floor is False and out.ratio is not None
    assert abs(out.ratio - (0.11 / 82.0) / 0.00207) < 1e-9


def test_the_floor_is_a_tenth_of_a_percent():
    assert svc.MIN_RANGE_PCT == 0.001


def test_just_over_the_floor_is_rated_and_just_under_is_not():
    # A hair either side: high − low over a close is not exact in floats.
    at = moves(A=(bars(100.0, svc.MIN_RANGE_PCT * 1.001), quote(100.1, 0.1)))["A"]
    under = moves(B=(bars(100.0, svc.MIN_RANGE_PCT * 0.999), quote(100.1, 0.1)))["B"]
    assert at.ratio is not None and not at.range_below_floor
    assert under.ratio is None and under.range_below_floor


def test_not_enough_history_is_not_the_floor():
    out = moves(NEW=(bars(50.0, 0.01)[:5], quote(51.0, 1.0)))["NEW"]
    assert out.ratio is None and out.range_below_floor is False
    assert out.reason == "Not enough stored daily prices for its normal day."


def test_rank_puts_a_floored_row_after_every_rated_one_and_before_missing_data():
    rows = svc.build_moves(
        ["SGOV", "KO", "NVDA", "NEW"],
        {"SGOV": bars(100.55, 0.00022), "KO": bars(70.0, 0.02), "NVDA": bars(180.0, 0.03),
         "NEW": bars(10.0, 0.02)[:3]},
        {"SGOV": quote(100.60, 0.05), "KO": quote(69.0, -1.0), "NVDA": quote(183.0, 3.0), "NEW": quote(10.1, 0.1)},
        SESSION,
    )
    assert [m.symbol for m in svc.rank(rows)] == ["KO", "NVDA", "SGOV", "NEW"]


def test_REGRESSION_an_ex_dividend_session_is_rated_with_the_payout_added_back():
    # Closed 100.10 the day before, paid $0.40, closed 99.72 raw.
    out = moves(X=(bars(99.72, 0.01, dividend=0.40), quote(99.72, -0.38)))["X"]
    assert out.ex_dividend == 0.40
    # move_pct is the price's own move, as the company page shows it.
    assert abs(out.move_pct - (99.72 / 100.10 - 1)) < 1e-12 and out.move_pct < 0
    # The rating is the move with the payout added back, which is not a fall.
    corrected = (99.72 + 0.40) / 100.10 - 1
    assert corrected > 0
    assert abs(out.ratio - corrected / out.range_pct) < 1e-12


def test_a_floored_row_on_its_ex_dividend_day_has_the_amount_and_no_ratio():
    out = moves(SGOV=(bars(100.10, 0.00022, dividend=0.38), quote(99.75, -0.35)))["SGOV"]
    assert out.ex_dividend == 0.38
    assert out.range_below_floor is True and out.ratio is None


def test_a_session_with_no_dividend_is_untouched():
    out = moves(Y=(bars(50.0, 0.02), quote(49.0, -1.0)))["Y"]
    assert out.ex_dividend is None
    assert abs(out.move_pct - (49.0 / 50.0 - 1)) < 1e-12


def test_a_dividend_on_an_older_stored_bar_is_not_added_to_todays_move():
    # The last stored bar is yesterday's ex-dividend; today's quote is a new session.
    out = moves(Z=(bars(50.0, 0.02, last_day=SESSION - timedelta(days=1), dividend=0.5), quote(49.0, -1.0)))["Z"]
    assert out.ex_dividend is None
    assert abs(out.move_pct - (49.0 / 50.0 - 1)) < 1e-12
