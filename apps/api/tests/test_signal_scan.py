"""What is unusual today about a stock's trend and indicators (Slice K4).

Fixed, made-up price histories on real trading days; each rule of the scan
has its own test.
"""
from __future__ import annotations

from datetime import date, datetime, timedelta

import numpy as np
import pandas as pd
import pytest

from app.models.price_bar import PriceBar
from app.services import signal_scan as svc
from app.services.market_calendar import is_trading_day


def _days(start: str, end: str) -> pd.DatetimeIndex:
    return pd.DatetimeIndex([d for d in pd.date_range(start, end) if is_trading_day(d.date())])


def _walk(start="2012-01-03", end="2026-12-24", seed=7, vol=0.015, volume=1_000_000.0) -> pd.DataFrame:
    idx = _days(start, end)
    rng = np.random.default_rng(seed)
    close = 50 * np.exp(np.cumsum(rng.normal(0.0003, vol, len(idx))))
    return pd.DataFrame({"open": close, "high": close * 1.01, "low": close * 0.99, "close": close,
                         "adjusted_close": close, "volume": volume, "split_coefficient": 1.0}, index=idx)


# ── Run counting ─────────────────────────────────────────────────────────────

def test_runs_split_when_more_than_ten_sessions_pass():
    mask = np.zeros(60, bool)
    mask[[2, 3, 5, 15]] = True          # 5 → 15 is 10 apart: one run
    mask[[30, 31]] = True               # 15 → 30 is 15 apart: a new run
    mask[[45]] = True                   # 31 → 45 is 14 apart: a new run
    assert svc._runs(mask) == [(2, 15), (30, 31), (45, 45)]
    assert svc._runs(np.zeros(5, bool)) == []


def test_a_reading_counts_its_earlier_runs_and_leaves_out_its_own():
    f = _walk()
    # Three earlier spikes far below the average, then today's.
    # Earlier drops deeper (x0.4) than today's (x0.6), so each counts.
    for i in (900, 1900, 2900):
        f.iloc[i:i + 3, f.columns.get_loc("close")] *= 0.4
    f["adjusted_close"] = f["close"]
    f.iloc[-1, f.columns.get_loc("close")] *= 0.6
    f.iloc[-1, f.columns.get_loc("adjusted_close")] = f["close"].iloc[-1]
    s = svc.scan_frame("TEST", f)
    d200 = next(r for r in s.always if r.key == "distance_200")
    assert d200.side == "low" and d200.unusual
    assert d200.earlier_runs == 3
    assert d200.recent_runs == sorted(d200.recent_runs, reverse=True)
    assert d200.too_few is True          # 3 < 5 earlier runs
    assert d200.record_date in {f.index[i].date() for i in range(len(f))}


# ── What to ignore ───────────────────────────────────────────────────────────

def test_REGRESSION_an_indicator_at_its_limit_is_not_unusual():
    """The hand test's stochastic RSI was "100th percentile" at its limit,
    a value it had held on 205 earlier days. A value that recurs exactly on
    more than 1% of days is not rare, whatever its percentile."""
    f = _walk()
    values = pd.Series(np.linspace(0, 99, len(f)), index=f.index)
    values.iloc[np.arange(300, len(f), 40)] = 100.0     # at its limit on ~2.5% of days
    values.iloc[-1] = 100.0
    c = svc.Candidate("bounded", "A bounded indicator", lambda frame: values)
    r = svc._assess(c, values, f["close"].to_numpy(), f.index, len(f) - 1, with_followed=False,
                    early=np.zeros(len(f), bool))
    assert r.share < 0.05                 # rare by share alone...
    assert r.unusual is False and "limit" in r.ignored


def test_REGRESSION_volume_on_a_half_day_session_is_not_a_reading():
    """Volume on Dec 24, a half-day, was "lowest 0.4%" in the hand test: it
    says nothing about interest in the stock."""
    f = _walk(end="2025-12-24")
    f.iloc[-1, f.columns.get_loc("volume")] = 50_000.0   # a twentieth of normal
    s = svc.scan_frame("TEST", f)
    assert not any(r.key in ("rvol", "mfi") for r in s.items)
    early = np.array([svc.is_early_close(d.date()) for d in f.index])
    series = svc.CANDIDATES[[c.key for c in svc.CANDIDATES].index("rvol")].compute(f)
    r = svc._assess(svc.CANDIDATES[[c.key for c in svc.CANDIDATES].index("rvol")], series,
                    f["close"].to_numpy(), f.index, len(f) - 1, with_followed=False, early=early)
    assert r.unusual is False and "half-day" in r.ignored


def test_the_look_back_window_after_the_first_bar_is_left_out():
    f = _walk()
    s = svc.scan_frame("TEST", f)
    assert all(r.history_start >= f.index[svc.WARMUP].date() for r in s.always)


# ── States ───────────────────────────────────────────────────────────────────

def test_under_three_years_of_bars_is_too_little_history():
    s = svc.scan_frame("NEWCO", _walk(start="2024-06-03"))
    assert s.status == "too_little_history" and s.items == [] and "too little history" in s.message


def test_no_stored_prices_says_so():
    s = svc.scan_frame("NONE", pd.DataFrame())
    assert s.status == "no_data" and "no stored prices" in s.message


def test_a_quiet_day_says_nothing_is_unusual_and_when_the_last_unusual_reading_was():
    f = _walk()
    # A sharp drop ten sessions ago, then back to normal.
    f.iloc[-12:-10, f.columns.get_loc("close")] *= 0.6
    f["adjusted_close"] = f["close"]
    s = svc.scan_frame("TEST", f, as_of=f.index[-11].date())
    assert s.items, "the drop day itself is unusual"
    later = svc.scan_frame("TEST", f)
    if not later.items:
        # The as-of date, always: "today" is wrong after the close.
        assert later.nothing_unusual == "Nothing in its trend or indicators was unusual at the close on Dec 24, 2026."
        assert later.last_unusual is not None and later.last_unusual >= f.index[-12].date()


def test_as_of_scans_the_history_up_to_that_day_only():
    f = _walk()
    day = f.index[-200].date()
    s = svc.scan_frame("TEST", f, as_of=day)
    assert s.as_of == day
    for r in s.always:
        for run in r.runs:
            assert run.start <= day


# ── Splits ───────────────────────────────────────────────────────────────────

def test_REGRESSION_a_split_is_never_a_reading():
    """Stored as the provider sends them: raw prices ten times higher and
    raw volume ten times lower before a 10-for-1 split."""
    f = _walk()
    split = len(f) - 30
    raw = f.copy()
    raw.iloc[:split, raw.columns.get_loc("close")] *= 10
    for col in ("open", "high", "low"):
        raw.iloc[:split, raw.columns.get_loc(col)] *= 10
    raw.iloc[:split, raw.columns.get_loc("volume")] /= 10
    raw.iloc[split, raw.columns.get_loc("split_coefficient")] = 10.0
    for back in (0, 10, 25, 29):
        day = raw.index[-1 - back].date()
        with_split = svc.scan_frame("TEST", raw, as_of=day)
        clean = svc.scan_frame("TEST", f, as_of=day)
        assert [r.key for r in with_split.items] == [r.key for r in clean.items], day
        assert [round(r.value, 9) for r in with_split.always] == [round(r.value, 9) for r in clean.always]


# ── What followed ────────────────────────────────────────────────────────────

def test_what_followed_each_earlier_run_and_the_baseline_are_plain_arithmetic():
    f = _walk()
    for i in (900, 1600, 2300, 3000, 3300, 3500):
        f.iloc[i:i + 2, f.columns.get_loc("close")] *= 0.4
    f["adjusted_close"] = f["close"]
    f.iloc[-1, f.columns.get_loc("close")] *= 0.6
    f.iloc[-1, f.columns.get_loc("adjusted_close")] = f["close"].iloc[-1]
    s = svc.scan_frame("TEST", f)
    d200 = next(r for r in s.always if r.key == "distance_200")
    closes = f["close"]
    assert d200.earlier_runs >= 5 and d200.too_few is False
    for run in d200.runs:
        i = closes.index.get_loc(pd.Timestamp(run.start))
        assert run.close == pytest.approx(closes.iloc[i])
        if i + 20 < len(closes):
            assert run.change[20] == pytest.approx(closes.iloc[i + 20] / closes.iloc[i] - 1)
    assert d200.followed.median[20] is not None and 0 <= d200.followed.share_higher[20] <= 1
    assert d200.baseline.days > d200.followed.days


# ── One per family ───────────────────────────────────────────────────────────

def test_REGRESSION_one_reading_per_family_the_others_listed_under_it():
    """On NVDA's Dec 15, 2026 the three shown were distance from the 50-day
    average, the 12/26 oscillator and distance from the 200-day average: one
    fact said three times. Only the family's rarest is shown."""
    f = _walk()
    f.iloc[-1, f.columns.get_loc("close")] *= 0.55
    f.iloc[-1, f.columns.get_loc("adjusted_close")] = f["close"].iloc[-1]
    s = svc.scan_frame("TEST", f)
    families = [r.family for r in s.items]
    assert len(families) == len(set(families)), families
    trend = next(r for r in s.items if r.family == "trend")
    others = [c.label for c in svc.CANDIDATES if c.family == "trend" and c.key != trend.key]
    assert trend.also and set(trend.also) <= set(others)


# ── Words ────────────────────────────────────────────────────────────────────

def test_sentences_state_facts_and_dates_only():
    f = _walk()
    f.iloc[-1, f.columns.get_loc("close")] *= 0.6
    f.iloc[-1, f.columns.get_loc("adjusted_close")] = f["close"].iloc[-1]
    s = svc.scan_frame("NVDA", f)
    text = " ".join(r.sentence for r in s.items + s.always).lower()
    assert "nvda closed" in text and "on dec 24, 2026." in text and "of days since" in text
    for banned in ("oversold", "overbought", "bullish", "bearish", "signal", "opportunity", "warning",
                   "will ", "expect", "likely", "buy", "sell"):
        assert banned not in text, banned


def test_every_phrase_is_plain_and_negative_figures_use_one_minus_sign():
    r = svc.Reading(key="ppo", label="", value=-10.4, as_of=date(2026, 12, 15), side="low", share=0.02, days=6000,
                    earlier_runs=3, recent_runs=[], record_value=-20.0, record_date=date(2002, 7, 23),
                    history_start=date(2000, 11, 1), unusual=True, ignored=None)
    by = {c.key: c for c in svc.CANDIDATES}
    assert svc.sentence("NVDA", by["ppo"], r).startswith(
        "NVDA's 12-day average was 10.4% below its 26-day average on Dec 15, 2026.")
    assert "% of its daily moves" in by["rsi"].phrase(23) and "RSI" in by["rsi"].phrase(23)
    assert "dollar volume" in by["mfi"].phrase(82) and "days its price rose" in by["mfi"].phrase(82)
    assert "0-to-100 gauge" in by["adx"].phrase(45)
    assert "standard deviations" in by["bb_bandwidth"].phrase(0.329)
    # A hyphen before a figure becomes the minus sign; words keep theirs.
    c = svc.Candidate("x", "x", lambda f: f, phrase=lambda v: f"'s 12-day figure was {v:.1f}")
    r.value = -3.2
    text = svc.sentence("NVDA", c, r)
    assert "\u22123.2" in text and "12-day" in text and "-3.2" not in text


# ── The route ────────────────────────────────────────────────────────────────

def test_the_route_reads_only_no_write_no_provider_call(db, monkeypatch):
    from app.api.routes import signal_scan as route
    from app.services.alpha_vantage import AlphaVantageClient
    from app.services.price_cache_service import PriceCacheService

    f = _walk()
    for day, row in f.iterrows():
        db.add(PriceBar(symbol="SCAN", trading_date=day.date(), open=row.open, high=row.high, low=row.low,
                        close=row.close, adjusted_close=row.adjusted_close, volume=int(row.volume),
                        dividend_amount=0.0, split_coefficient=1.0, source="alpha_vantage",
                        fetched_at=datetime.utcnow()))
    db.commit()

    def refuse(*args, **kwargs):
        raise AssertionError("the scan must not fetch")

    monkeypatch.setattr(AlphaVantageClient, "_request", refuse)
    monkeypatch.setattr(PriceCacheService, "ensure_history", refuse)
    monkeypatch.setattr(db, "commit", refuse)
    monkeypatch.setattr(route, "_cache", {})
    before = db.query(PriceBar).filter(PriceBar.symbol == "SCAN").count()
    response = route.get_signal_scan("scan", as_of=None, years=None, db=db)
    assert response.status == "ok" and response.as_of == f.index[-1].date()
    assert [r.key for r in response.always] == ["distance_200", "distance_50"]
    assert not db.new and not db.dirty and not db.deleted
    assert db.query(PriceBar).filter(PriceBar.symbol == "SCAN").count() == before
    # The same last bar: the cached answer.
    assert route.get_signal_scan("SCAN", as_of=None, years=None, db=db) is response


# ── Side words that assume no sign ───────────────────────────────────────────

def _side_case(key: str, usual: float, today: float) -> str:
    """A reading of `key` whose history sits around `usual` and is `today`
    now, worded as the scan words it."""
    f = _walk()
    rng = np.random.default_rng(3)
    values = pd.Series(usual + rng.normal(0, abs(usual) * 0.2 + 0.01, len(f)), index=f.index)
    values.iloc[-1] = today
    c = next(c for c in svc.CANDIDATES if c.key == key)
    r = svc._assess(c, values, f["close"].to_numpy(), f.index, len(f) - 1, with_followed=False,
                    early=np.zeros(len(f), bool))
    r.sentence = svc.sentence("AAPL", c, r)
    return r


@pytest.mark.parametrize("key, phrase", [("distance_200", "200-day"), ("distance_50", "50-day")])
def test_REGRESSION_above_its_average_on_the_low_side_is_not_called_below(key, phrase):
    """Production, Dec 24, 2026: "AAPL closed 10.8% above its 200-day
    average … It has been at least this far below on 46% of days". The side
    is counted against AAPL's own median (usually further above), so +10.8%
    is its low side; the words must not say "below" of a value above."""
    r = _side_case(key, usual=0.30, today=0.108)
    assert r.side == "low"
    assert f"closed 10.8% above its {phrase} average" in r.sentence
    assert "It has been at or below this on" in r.sentence
    assert "far below" not in r.sentence and "far above" not in r.sentence


def test_below_its_average_on_the_high_side_is_not_called_above():
    """The opposite case: a stock that usually sits 30% below its 200-day
    average, now 5% below, is on its HIGH side."""
    r = _side_case("distance_200", usual=-0.30, today=-0.05)
    assert r.side == "high"
    assert "closed 5.0% below its 200-day average" in r.sentence.replace("\u2212", "-")
    assert "It has been at or above this on" in r.sentence
    assert "far above" not in r.sentence


def test_every_indicator_words_both_sides_without_a_sign():
    f = _walk()
    for c in svc.CANDIDATES:
        for side in ("high", "low"):
            r = svc.Reading(key=c.key, label=c.label, value=0.05, as_of=date(2026, 12, 24), side=side, share=0.3,
                            days=6000, earlier_runs=7, recent_runs=[], record_value=0.0, record_date=date(2020, 1, 2),
                            history_start=date(2000, 11, 1), unusual=False, ignored=None)
            rest = svc.sentence("AAPL", c, r).split(". It has been ", 1)[1]
            assert rest.startswith("at or above this on" if side == "high" else "at or below this on"), (c.key, rest)
