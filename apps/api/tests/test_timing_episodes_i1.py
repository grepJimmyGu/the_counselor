"""Revamp I1: every measured position on the timing view, and the exit
figure per stock. Additive; no new broker or provider call."""

from __future__ import annotations

from datetime import date, timedelta

from app.api.routes import mirror as mirror_route
from app.api.routes.snaptrade import ExitGapSymbolView, ExitGapView
from app.services.mirror.measurements import exit_gap
from app.services.mirror.reconstruction import build_episodes
from app.services.timing.analytics import analyse_episode
from app.services.timing.bars import BarSeries


def _series(closes, start=date(2026, 1, 5), symbol="NVDA"):
    rows, d = [], start
    for c in closes:
        while d.weekday() >= 5:
            d += timedelta(days=1)
        rows.append({"trading_date": d, "open": c, "high": c, "low": c,
                     "close": c, "volume": 1_000_000, "split_coefficient": 1.0})
        d += timedelta(days=1)
    return BarSeries.from_rows(symbol, rows)


def _t(kind, symbol, units, price, day):
    return {"account_id": "a1", "type": kind, "symbol": symbol, "units": units,
            "price": price, "fee": 0.0, "trade_date": day}


def _analysed(closes, buy_i, sell_i, buy_price, sell_price, symbol="NVDA"):
    series = _series(closes, symbol=symbol)
    eps, excl = build_episodes([
        _t("BUY", symbol, 10, buy_price, series.dates[buy_i].isoformat()),
        _t("SELL", symbol, 10, sell_price, series.dates[sell_i].isoformat()),
    ])
    assert not excl
    return analyse_episode(eps[0], series, with_state=False), series


# ── the ring: 20 trading days after the sale, from entry ────────────────────


def test_after_exit_20d_from_entry_is_the_close_20_bars_after_the_sale_over_the_entry():
    # Bought at 100, sold at 110 on bar 10; bar 30 closes at 130.
    closes = [100.0] * 10 + [110.0] * 20 + [130.0] + [130.0] * 5
    a, _ = _analysed(closes, 0, 10, 100.0, 110.0)
    assert a.after_exit_20d_from_entry is not None
    assert abs(a.after_exit_20d_from_entry - 0.30) < 1e-12


def test_it_is_none_when_the_20th_bar_is_beyond_the_stored_window():
    a, _ = _analysed([100.0] * 25, 0, 10, 100.0, 110.0)
    assert a.after_exit_20d_from_entry is None


def test_an_open_position_has_none():
    series = _series([100.0] * 40)
    eps, _ = build_episodes([_t("BUY", "NVDA", 10, 100.0, series.dates[0].isoformat())])
    a = analyse_episode(eps[0], series, with_state=False)
    assert a.after_exit_20d_from_entry is None


# ── the episode view ────────────────────────────────────────────────────────


def test_the_episode_view_carries_every_field_and_flags_same_day():
    closes = [100.0] * 10 + [110.0] * 30
    a, _ = _analysed(closes, 0, 10, 100.0, 110.0)
    v = mirror_route._episode_view(a)
    assert v.symbol == "NVDA" and v.opened_on < v.closed_on
    assert v.units == 10 and v.entry_price == 100.0 and v.exit_price == 110.0
    assert abs(v.realised_return - 0.10) < 1e-12
    assert v.mae == 0.0 and abs(v.mfe - 0.10) < 1e-12
    assert v.after_exit_5d == 0.0 and v.after_exit_20d == 0.0   # flat after the sale
    assert abs(v.after_exit_20d_from_entry - 0.10) < 1e-12
    assert v.same_day is False and v.setup is None              # no state asked for

    same, _ = _analysed([100.0] * 40, 3, 3, 100.0, 101.0)
    sv = mirror_route._episode_view(same)
    assert sv.same_day is True and sv.mae is None and sv.mfe is None


def test_episodes_are_newest_first_capped_and_counted():
    analysed = []
    for k in range(210):
        series = _series([100.0] * 40, start=date(2025, 1, 6) + timedelta(days=k))
        eps, _ = build_episodes([
            _t("BUY", f"S{k:03d}", 1, 100.0, series.dates[0].isoformat()),
            _t("SELL", f"S{k:03d}", 1, 101.0, series.dates[2].isoformat()),
        ])
        analysed.append(analyse_episode(eps[0], series, with_state=False))
    views = mirror_route.episodes_newest_first(analysed)
    assert len(views) == mirror_route.EPISODES_CAP == 200
    closed = [v.closed_on for v in views]
    assert closed == sorted(closed, reverse=True)
    # The 10 oldest are the ones left out.
    assert {v.symbol for v in views}.isdisjoint({f"S{k:03d}" for k in range(10)})


def test_ties_on_the_same_day_order_by_symbol():
    analysed = []
    for sym in ["MSFT", "AAPL", "NVDA"]:
        a, _ = _analysed([100.0] * 40, 0, 5, 100.0, 101.0, symbol=sym)
        analysed.append(a)
    assert [v.symbol for v in mirror_route.episodes_newest_first(analysed)] == ["AAPL", "MSFT", "NVDA"]


def test_an_empty_record_serialises_with_no_episodes():
    payload = mirror_route.TimingView().model_dump()
    assert payload["episodes"] == [] and payload["episodes_count"] == 0


# ── the exit figure per stock ───────────────────────────────────────────────


def _closes(**kw):
    return {s.upper(): (date(2026, 8, 26), v) for s, v in kw.items()}


def test_by_symbol_sums_to_the_exit_figure_and_is_largest_first_both_signs():
    out = exit_gap([
        _t("SELL", "NVDA", 100, 100.0, "2026-02-01"),   # +5,000
        _t("SELL", "NVDA", 10, 140.0, "2026-03-01"),    # +100
        _t("SELL", "AAPL", 50, 300.0, "2026-02-10"),    # −7,500
        _t("SELL", "KO", 3, 70.0, "2026-02-11"),        # +3
    ], _closes(NVDA=150.0, AAPL=150.0, KO=71.0))
    assert out.by_symbol == [("AAPL", -7500.0, 1), ("NVDA", 5100.0, 2), ("KO", 3.0, 1)]
    assert abs(sum(d for _, d, _ in out.by_symbol) - out.dollars) < 1e-9
    assert sum(n for _, _, n in out.by_symbol) == out.sells_measured


def test_the_view_sums_to_the_rounded_figure_within_a_cent_a_row():
    out = exit_gap([
        _t("SELL", "A", 3, 10.001, "2026-02-01"),
        _t("SELL", "B", 7, 20.004, "2026-02-01"),
    ], _closes(A=11.0, B=19.0))
    rows = [ExitGapSymbolView(symbol=s, dollars=round(d, 2), sells_measured=n) for s, d, n in out.by_symbol]
    assert abs(sum(r.dollars for r in rows) - round(out.dollars, 2)) <= 0.005 * len(rows) + 1e-9


def test_unpriced_and_skipped_sales_are_not_in_by_symbol():
    out = exit_gap([
        _t("SELL", "NVDA", 10, 100.0, "2026-02-01"),
        _t("SELL", "GONE", 10, 5.0, "2026-02-01"),
        _t("SELL", "SKIP", 10, 5.0, "2026-02-01"),
    ], _closes(NVDA=110.0, SKIP=6.0), skip_symbols={"SKIP"})
    assert [s for s, _, _ in out.by_symbol] == ["NVDA"]


def test_the_exit_view_defaults_to_no_rows():
    v = ExitGapView(dollars=0, is_material=False, sells_measured=0, sells_total=0, symbols_measured=0)
    assert v.by_symbol == []


# ── review: open positions (the setup win rate, and the open count) ─────────


def _open(closes, buy_i, buy_price, symbol="NVDA"):
    series = _series(closes, symbol=symbol)
    eps, _ = build_episodes([_t("BUY", symbol, 10, buy_price, series.dates[buy_i].isoformat())])
    return analyse_episode(eps[0], series, with_state=False)


def test_REGRESSION_a_setups_win_rate_is_over_positions_with_a_result():
    """Two closed winners and one still-open position in one group read 67%
    (wins / n); the open one has no result, so it is 2 of 2."""
    from app.services.timing.report import build_report

    win1, _ = _analysed([100.0] * 10 + [110.0] * 30, 0, 10, 100.0, 110.0)
    win2, _ = _analysed([100.0] * 10 + [105.0] * 30, 0, 10, 100.0, 105.0, symbol="AMD")
    still_open = _open([100.0] * 40, 0, 100.0, symbol="TSLA")
    rep = build_report([win1, win2, still_open])
    row = next(r for r in rep.setups if r.setup is None)
    assert row.n == 3 and row.closed == 2 and row.wins == 2
    assert row.win_rate == 1.0


def test_the_setup_view_carries_closed():
    v = mirror_route.SetupView(setup="breakout", n=3, closed=2, wins=1, win_rate=0.5)
    assert v.model_dump()["closed"] == 2


def test_open_positions_are_counted_over_all_measured_not_the_200():
    analysed = []
    for k in range(205):
        series = _series([100.0] * 40, start=date(2025, 1, 6) + timedelta(days=k))
        eps, _ = build_episodes([
            _t("BUY", f"S{k:03d}", 1, 100.0, series.dates[0].isoformat()),
            _t("SELL", f"S{k:03d}", 1, 101.0, series.dates[2].isoformat()),
        ])
        analysed.append(analyse_episode(eps[0], series, with_state=False))
    # Three open positions, opened early enough to fall outside the 200 newest.
    for k in range(3):
        analysed.append(_open([100.0] * 40, 0, 100.0, symbol=f"OPEN{k}"))
    assert mirror_route.open_count(analysed) == 3
    assert mirror_route.TimingView().model_dump()["episodes_open"] == 0
