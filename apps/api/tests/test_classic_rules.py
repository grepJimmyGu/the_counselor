"""Slice L5 — the classic-rules table: every published rule on one stock.

Synthetic bars (tests/engine_golden_cases.seed_bars) under real tickers;
provider requests are counted and answered with nothing. The clock is
Thursday 2026-12-24 after the close (an early close), so the session is
Dec 24.

Slice M2a: the default period is 18 months (it was ten years), so the first
test's start date changed from Dec 2016 to Jun 24, 2025, openly.
"""
from __future__ import annotations

import asyncio
import hashlib
import json
import os
import time
from datetime import date, datetime, timezone
from types import SimpleNamespace

import pandas as pd
import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine, inspect, text
from sqlalchemy.orm import sessionmaker
from sqlalchemy.pool import StaticPool

import app.models  # noqa: F401
from app.api.deps import _LEGACY_USER_ID, get_current_user_or_anonymous
from app.api.routes import classic_rules as route
from app.data.classic_rules import CLASSIC_RULES, DROPPED
from app.db.migrations import run_startup_migrations
from app.db.session import Base, get_db
from app.main import app
from app.models.backtest import BacktestRecord
from app.models.classic_rule_table import ClassicRuleTable
from app.models.price_bar import PriceBar
from app.schemas.strategy import StrategyJSON
from app.services import classic_rules as svc
from app.services import price_data_service
from app.services.alpha_vantage import AlphaVantageClient
from app.services.backtester.engine import BacktestEngine
from app.services.price_cache_service import PriceCacheService
from tests import engine_golden_cases as golden

EVENING = datetime(2026, 12, 24, 23, 45, tzinfo=timezone.utc)
SESSION = date(2026, 12, 24)
NAMES = {"AAA": "NVDA", "BBB": "AAPL", "CCC": "MSFT", "SPY": "SPY", "DDD": "KO", "EEE": "PG", "TLT": "TLT"}


@pytest.fixture
def world(monkeypatch):
    engine = create_engine("sqlite://", connect_args={"check_same_thread": False}, poolclass=StaticPool, future=True)
    Base.metadata.create_all(engine)
    run_startup_migrations(engine)
    maker = sessionmaker(bind=engine, autoflush=False, autocommit=False, future=True)
    with maker() as db:
        golden.seed_bars(db)
        for synthetic, real in NAMES.items():
            if synthetic != real:
                db.query(PriceBar).filter(PriceBar.symbol == synthetic).update({"symbol": real})
        # A stock whose stored prices end long ago, and one with a few months.
        for row in db.query(PriceBar).filter(PriceBar.symbol == "KO", PriceBar.trading_date > date(2026, 9, 1)):
            db.delete(row)
        db.query(PriceBar).filter(PriceBar.symbol == "PG", PriceBar.trading_date < date(2026, 3, 1)).delete()
        db.commit()

    import app.db.session as session_module
    monkeypatch.setattr(svc, "_session_local", lambda: maker)
    monkeypatch.setattr(session_module, "SessionLocal", maker)
    monkeypatch.setattr(route, "_now", lambda: EVENING)
    w = SimpleNamespace(maker=maker, provider=[], computed=[])

    async def fetch(self, symbol, outputsize="full"):
        w.provider.append((symbol, outputsize))
        return []

    monkeypatch.setattr(AlphaVantageClient, "fetch_daily_adjusted", fetch)
    # Stale means more than four days behind Dec 24, whatever today is.
    monkeypatch.setattr(PriceCacheService, "is_stale",
                        lambda self, latest, ref: latest is None or latest < date(2026, 12, 20))
    price_data_service._top_up_attempts.clear()

    real = svc.compute_sync

    def counted(symbol, session, period="18m"):
        w.computed.append(symbol if period == "18m" else f"{symbol} {period}")
        return real(symbol, session, period)

    monkeypatch.setattr(svc, "compute_sync", counted)
    app.dependency_overrides[get_db] = lambda: maker()
    app.dependency_overrides[get_current_user_or_anonymous] = lambda: SimpleNamespace(id="user-1")
    w.client = TestClient(app)
    yield w
    app.dependency_overrides.pop(get_db, None)
    app.dependency_overrides.pop(get_current_user_or_anonymous, None)
    engine.dispose()


def ask(w, symbol, period=None):
    body = {"symbol": symbol}
    if period is not None:
        body["period"] = period
    return w.client.post("/api/classic-rules", json=body)


def signed_out():
    app.dependency_overrides[get_current_user_or_anonymous] = lambda: SimpleNamespace(id=_LEGACY_USER_ID)


# ── the table ────────────────────────────────────────────────────────────────


def test_every_rule_in_a_fixed_order_with_the_count(world):
    body = ask(world, "NVDA").json()
    assert body["status"] == "ready" and body["session_date"] == "2026-12-24"
    assert [r["id"] for r in body["rows"]] == [r.id for r in CLASSIC_RULES]
    assert all(r["status"] == "ran" for r in body["rows"])
    above = sum(r["against_holding"] == "above" for r in body["rows"])
    below = sum(r["against_holding"] == "below" for r in body["rows"])
    assert body["count_line"] == (f"5 published rules on NVDA, {svc.when(date.fromisoformat(body['first_date']))} "
                                  f"to Dec 24, 2026: {above} ended above holding, {below} below.")
    # 18 months by default (was ten years, Dec 2016, before Slice M2a).
    assert body["first_date"] == "2025-06-24" and (body["transaction_cost_bps"], body["slippage_bps"]) == (5, 5)
    # No ranking: the same order whatever the results.
    endings = [r["ending_value"] for r in body["rows"]]
    assert endings != sorted(endings) or endings != sorted(endings, reverse=True) or len(set(endings)) == 1
    for word in ("best", "worst", "winner", "recommend", "should"):
        assert word not in str(body).lower()


@pytest.mark.parametrize("symbol,period", [("NVDA", None), ("AAPL", None), ("MSFT", None), ("NVDA", "10y"),
                                           ("AAPL", "6m")])
def test_each_row_is_a_hand_run_of_the_engine(world, symbol, period):
    """Done when: every rule's figures match a run of the engine on the same
    rule, period, money and costs, for three stocks and three periods."""
    body = ask(world, symbol, period).json()
    start, end = date.fromisoformat(body["first_date"]), SESSION
    engine = BacktestEngine()
    with world.maker() as db:
        for rule, row in zip(CLASSIC_RULES, body["rows"]):
            result = asyncio.run(engine.run(db, StrategyJSON(**svc.strategy_body(rule, symbol, start, end)),
                                            persist=False))
            s = result.summary
            assert (row["ending_value"], row["held_ending_value"]) == (s.rule.ending_value, s.held.ending_value)
            assert (row["largest_fall"], row["held_largest_fall"]) == (s.rule.largest_fall, s.held.largest_fall)
            assert (row["trades"], row["share_of_days_in_stock"]) == (s.trades.finished, s.share_of_days_holding)
            assert row["in_stock_at_end"] == s.in_stock_at_end
            assert s.first_date == start


def test_nothing_is_written_to_backtests(world):
    ask(world, "NVDA")
    with world.maker() as db:
        assert db.query(BacktestRecord).count() == 0


def test_the_rows_carry_the_source_and_what_differs(world):
    rows = {r["id"]: r for r in ask(world, "NVDA").json()["rows"]}
    for rule in CLASSIC_RULES:
        assert rows[rule.id]["source"] and rows[rule.id]["checked"] and rows[rule.id]["differs_from_source"]
    pullback = rows["connors-rsi2-pullback"]
    assert pullback["sentence"] == ("Buy NVDA at a close above its 200-day average with its 2-day RSI under 5; "
                                    "sell at the first close above its 5-day average.")
    assert "Connors" in pullback["source"] and pullback["rule_test"]["exit_rules"]
    assert rows["bll-1-200"]["rule_test"] == {"template": "k2-above-average", "strategy_type": "moving_average_filter",
                                              "rules": [{"lookback_days": 200}], "exit_rules": None}


def test_a_paper_bot_is_offered_only_where_a_bot_can_run_the_rule(world):
    from app.services.paper_bots import RULES

    rows = {r["id"]: r for r in ask(world, "NVDA").json()["rows"]}
    for rule in CLASSIC_RULES:
        assert rows[rule.id]["paper_bot"] == (rule.strategy_type in RULES)
    assert rows["connors-rsi2-pullback"]["paper_bot"] is False


def test_a_rule_that_fails_is_a_row_that_says_so(world, monkeypatch):
    real = BacktestEngine.run

    async def run(self, db, strategy, **kw):
        if any(r.primitive_id == "rsi" for r in strategy.rules):   # the pullback only
            raise RuntimeError("broken")
        return await real(self, db, strategy, **kw)

    monkeypatch.setattr(BacktestEngine, "run", run)
    body = ask(world, "NVDA").json()
    assert body["status"] == "ready"
    failed = [r for r in body["rows"] if r["status"] == "could_not_run"]
    assert [r["id"] for r in failed] == ["connors-rsi2-pullback"]
    assert failed[0]["reason"] == "The test of this rule could not be run." and failed[0]["ending_value"] is None
    assert body["count_line"].endswith(" 1 could not run.")


def test_a_missing_summary_is_a_row_that_says_so(world, monkeypatch):
    real = BacktestEngine.run

    async def run(self, db, strategy, **kw):
        result = await real(self, db, strategy, **kw)
        if strategy.strategy_type == "moving_average_crossover":
            result.summary = None
        return result

    monkeypatch.setattr(BacktestEngine, "run", run)
    rows = ask(world, "NVDA").json()["rows"]
    assert [r["status"] for r in rows].count("could_not_run") == 1   # the golden cross


# ── storage ──────────────────────────────────────────────────────────────────


def test_kept_for_the_session_and_opens_in_under_a_second(world):
    ask(world, "NVDA")
    assert world.computed == ["NVDA"]
    started = time.perf_counter()
    again = ask(world, "NVDA").json()
    assert time.perf_counter() - started < 1.0
    assert world.computed == ["NVDA"] and again["status"] == "ready"
    with world.maker() as db:
        [row] = db.query(ClassicRuleTable).all()
        assert (row.symbol, row.session_date, row.rules_version) == ("NVDA", SESSION, svc.RULES_VERSION)


def test_the_next_close_computes_again_and_drops_the_old_table(world, monkeypatch):
    ask(world, "NVDA")
    with world.maker() as db:
        db.query(ClassicRuleTable).update({"session_date": date(2026, 12, 23)})
        db.commit()
    ask(world, "NVDA")
    assert world.computed == ["NVDA", "NVDA"]
    with world.maker() as db:
        assert [r.session_date for r in db.query(ClassicRuleTable).all()] == [SESSION]


def test_a_table_from_an_earlier_rule_list_is_replaced_the_same_session(world):
    ask(world, "NVDA")
    with world.maker() as db:
        db.query(ClassicRuleTable).update({"rules_version": "an,older,list"})
        db.commit()
    ask(world, "NVDA")
    ask(world, "NVDA")
    assert world.computed == ["NVDA", "NVDA"]   # recomputed once, then served
    with world.maker() as db:
        [row] = db.query(ClassicRuleTable).all()
        assert row.rules_version == svc.RULES_VERSION


def test_signed_out_only_the_stored_table_is_served(world):
    signed_out()
    body = ask(world, "NVDA").json()
    assert (body["status"], body["message"]) == ("not_run", "Sign in to run the rules on NVDA.")
    assert world.computed == [] and world.provider == []
    app.dependency_overrides[get_current_user_or_anonymous] = lambda: SimpleNamespace(id="user-1")
    ask(world, "NVDA")
    signed_out()
    assert ask(world, "NVDA").json()["status"] == "ready" and world.computed == ["NVDA"]


# ── prices ───────────────────────────────────────────────────────────────────


def test_the_provider_is_asked_at_most_once_per_symbol_per_table(world):
    ask(world, "NVDA")
    per_symbol = {}
    for symbol, _ in world.provider:
        per_symbol[symbol] = per_symbol.get(symbol, 0) + 1
    assert all(n <= 1 for n in per_symbol.values()), world.provider
    assert set(per_symbol) <= {"NVDA", "SPY"}


def test_a_stale_stock_shows_where_its_prices_end_and_runs_nothing(world):
    body = ask(world, "KO").json()
    assert body["status"] == "stale" and body["rows"] == []
    assert body["message"].startswith("Livermore's stored prices for KO end on Sep 1, 2026") or \
        body["message"].startswith("Livermore's stored prices for KO end on Aug")
    with world.maker() as db:
        assert db.query(ClassicRuleTable).count() == 0
    assert sum(1 for s, _ in world.provider if s == "KO") <= 1


def test_too_little_history(world):
    body = ask(world, "PG").json()
    assert body["status"] == "too_little_history" and body["rows"] == []


def test_a_stock_livermore_does_not_cover(world):
    body = ask(world, "ZZZZZ").json()
    assert (body["status"], body["message"]) == ("not_covered", "Livermore doesn't run the rules on this stock.")
    assert world.computed == []


def test_every_dropped_rule_says_why():
    assert len(DROPPED) == 7 and all(d["rule"] and d["reason"] for d in DROPPED)
    names = " ".join(d["rule"] for d in DROPPED)
    for left_out in ("1-50, 1-150", "RSI 30/70", "Squeeze", "200-day filter", "12-month momentum", "Turtle", "ADX"):
        assert left_out in names


def test_one_row_per_kind_of_rule_and_every_row_says_what_was_read():
    assert [r.id for r in CLASSIC_RULES] == ["bll-1-200", "golden-cross-50-200", "stw-support-resistance-50",
                                             "macd-signal-12-26-9", "connors-rsi2-pullback"]
    for rule in CLASSIC_RULES:
        assert rule.checked.startswith("Read 2026-12-28: ")
    # "checked" never implies an original that was not read.
    by_id = {r.id: r for r in CLASSIC_RULES}
    assert "BLL's paper itself was not read" in by_id["bll-1-200"].checked
    assert "The book itself was not read" in by_id["connors-rsi2-pullback"].checked
    assert "the paper itself" in by_id["stw-support-resistance-50"].checked
    assert "Appel's own writing was not read" in by_id["macd-signal-12-26-9"].differs


# ── each rule by hand, on every session of the test ──────────────────────────


def _held_and_closes(world, rule, symbol="NVDA"):
    engine = BacktestEngine()
    body = svc.strategy_body(rule, symbol, date(2016, 12, 26), SESSION)
    with world.maker() as db:
        weights, _, _, _ = asyncio.run(engine.test_period_weights(db, StrategyJSON(**body)))
        universe, _ = asyncio.run(engine._load_prices(db, StrategyJSON(**body)))
    return (weights.iloc[:, 0] > 0), universe[symbol]["adjusted_close"]


def _latch(index, entry, exit_):
    inside, out = False, []
    for dt in index:
        if inside:
            if exit_[dt]:
                inside = False
        elif entry[dt] and not exit_[dt]:
            inside = True
        out.append(inside)
    return out


def test_the_breakout_rule_by_hand(world):
    """In at a close above the highest of the previous 50 closes, out at a
    close below the lowest of the previous 50 (Sullivan, Timmermann & White's
    support and resistance, n = 50), worked out from the closes."""
    rule = next(r for r in CLASSIC_RULES if r.id == "stw-support-resistance-50")
    held, close = _held_and_closes(world, rule)
    entry = close > close.rolling(50).max().shift(1)
    exit_ = close < close.rolling(50).min().shift(1)
    by_hand = dict(zip(close.index, _latch(close.index, entry, exit_)))
    assert held.tolist() == [by_hand[d] for d in held.index]
    assert 0 < int(held.sum()) < len(held)


def test_the_macd_rule_by_hand(world):
    """Held while MACD(12, 26) is above its 9-day signal line, worked out
    from the closes with exponential averages."""
    rule = next(r for r in CLASSIC_RULES if r.id == "macd-signal-12-26-9")
    held, close = _held_and_closes(world, rule)
    macd = close.ewm(span=12, adjust=False).mean() - close.ewm(span=26, adjust=False).mean()
    above = (macd - macd.ewm(span=9, adjust=False).mean()) > 0
    assert held.tolist() == above.reindex(held.index).tolist()


def test_the_golden_cross_by_hand(world):
    rule = next(r for r in CLASSIC_RULES if r.id == "golden-cross-50-200")
    held, close = _held_and_closes(world, rule)
    above = close.rolling(50).mean() > close.rolling(200).mean()
    assert held.tolist() == above.reindex(held.index).tolist()


# ── periods (Slice M2a) ──────────────────────────────────────────────────────


def test_months_back_on_the_calendar():
    assert svc.months_before(date(2026, 12, 24), 18) == date(2025, 6, 24)
    assert svc.months_before(date(2026, 8, 31), 6) == date(2026, 2, 28)
    assert svc.months_before(date(2024, 3, 31), 1) == date(2024, 2, 29)
    assert svc.months_before(date(2026, 1, 15), 120) == date(2016, 1, 15)


def test_the_default_is_18_months_and_every_period_is_offered(world):
    body = ask(world, "NVDA").json()
    assert body["period"] == "18m" and body["note"] is None
    assert [(p["id"], p["label"]) for p in body["periods"]] == [
        ("6m", "6 months"), ("1y", "1 year"), ("18m", "18 months"), ("3y", "3 years"), ("5y", "5 years"),
        ("10y", "10 years")]
    assert body["count_line"].startswith("5 published rules on NVDA, Jun 24, 2025 to Dec 24, 2026: ")
    # Every answer carries them, a refused one too.
    refused = ask(world, "ZZZZZ", "3y").json()
    assert refused["period"] == "3y" and len(refused["periods"]) == 6


@pytest.mark.parametrize("period,first", [("6m", "2026-06-24"), ("1y", "2025-12-24"), ("18m", "2025-06-24"),
                                          ("3y", "2023-12-25"), ("5y", "2021-12-24"), ("10y", "2016-12-26")])
def test_each_period_starts_that_many_months_back(world, period, first):
    """Calendar months back from the session, then the first session on or
    after (Dec 24, 2023 and Dec 24, 2016 were weekends)."""
    body = ask(world, "NVDA", period).json()
    assert (body["status"], body["period"], body["first_date"], body["last_date"]) == (
        "ready", period, first, "2026-12-24")
    assert all(r["status"] == "ran" for r in body["rows"])


def test_a_period_not_offered_is_refused(world):
    assert ask(world, "NVDA", "2y").status_code == 422
    assert world.computed == []


def test_each_period_is_its_own_stored_table(world):
    ask(world, "NVDA")
    ask(world, "NVDA", "10y")
    ask(world, "NVDA")
    ask(world, "NVDA", "10y")
    assert world.computed == ["NVDA", "NVDA 10y"]
    with world.maker() as db:
        assert sorted(r.period for r in db.query(ClassicRuleTable).all()) == ["10y", "18m"]
    # Signed out: the stored table of the period asked for, and no other.
    signed_out()
    assert ask(world, "NVDA", "10y").json()["first_date"] == "2016-12-26"
    assert ask(world, "NVDA", "3y").json()["status"] == "not_run"


def test_the_next_close_drops_every_period_of_the_old_session(world):
    ask(world, "NVDA")
    ask(world, "NVDA", "6m")
    with world.maker() as db:
        db.query(ClassicRuleTable).update({"session_date": date(2026, 12, 23)})
        db.commit()
    ask(world, "NVDA", "6m")
    with world.maker() as db:
        assert [(r.session_date, r.period) for r in db.query(ClassicRuleTable).all()] == [(SESSION, "6m")]


@pytest.mark.parametrize("period", [p for p, _, _ in svc.PERIODS])
def test_every_rule_has_its_200_day_average_on_the_first_day(world, period):
    """The engine loads at least 200 sessions before the table's first day for
    every rule, the pullback (custom_build) included: the classic-rules
    service asks it for CUSTOM_BUILD_LOOKBACK_DAYS. Before this, custom_build
    got the engine's default 252 calendar days (about 180 sessions), so the
    pullback's 200-day average first existed some 14 sessions in: 11% of a
    6-month table, and the row did not say so."""
    start = svc.period_start(SESSION, period)
    engine = svc._engine()
    with world.maker() as db:
        for rule in CLASSIC_RULES:
            body = svc.strategy_body(rule, "NVDA", start, SESSION)
            universe, _ = asyncio.run(engine._load_prices(db, StrategyJSON(**body)))
            closes = universe["NVDA"]["adjusted_close"]
            first = closes.index[closes.index >= pd.Timestamp(start)][0]
            assert int((closes.index < first).sum()) >= 200, (rule.id, period)
            # The 200-day average of the closes has a value on the first day.
            assert not pd.isna(closes.rolling(200).mean().loc[first]), (rule.id, period)


def test_every_other_caller_keeps_the_engines_default_load_window():
    """Opt-in: a plain BacktestEngine still loads 252 calendar days for
    custom_build (the 23-strategy golden fixture runs with it), and the
    window is read for custom_build only."""
    from app.services.backtester import engine as engine_module

    plain, longer = BacktestEngine(), BacktestEngine(custom_build_lookback_days=305)
    custom = StrategyJSON(**svc.strategy_body(next(r for r in CLASSIC_RULES if r.id == "connors-rsi2-pullback"),
                                              "NVDA", date(2025, 6, 24), SESSION))
    other = StrategyJSON(**svc.strategy_body(CLASSIC_RULES[0], "NVDA", date(2025, 6, 24), SESSION))
    assert engine_module.CUSTOM_BUILD_LOOKBACK_DAYS == 252
    assert (plain._compute_lookback(custom), longer._compute_lookback(custom)) == (252, 305)
    assert plain._compute_lookback(other) == longer._compute_lookback(other) == 305   # 200-day filter: its own


def test_the_start_moves_forward_when_the_stored_history_is_short(world):
    with world.maker() as db:
        db.query(PriceBar).filter(PriceBar.symbol == "MSFT", PriceBar.trading_date < date(2025, 1, 2)).delete()
        db.commit()
    body = ask(world, "MSFT").json()
    assert body["status"] == "ready" and body["period"] == "18m"
    assert body["first_date"] == "2026-02-06"      # Jan 2, 2025 + 400 days
    assert body["note"] == ("Livermore's stored prices for MSFT begin on Jan 2, 2025, so the test starts on "
                            "Feb 6, 2026, not Jun 24, 2025: the rules need their averages worked out first.")
    assert body["count_line"].startswith("5 published rules on MSFT, Feb 6, 2026 to Dec 24, 2026: ")


def _summary(finished, open_trade, ending, held_ending):
    return SimpleNamespace(
        rule=SimpleNamespace(ending_value=ending, largest_fall=0.0),
        held=SimpleNamespace(ending_value=held_ending, largest_fall=-0.2),
        trades=SimpleNamespace(finished=finished), open_trade=open_trade,
        share_of_days_holding=0.0 if (finished == 0 and open_trade is None) else 0.4,
        in_stock_at_end=open_trade is not None)


def test_a_rule_with_no_trade_says_so_and_counts_as_neither():
    rule = CLASSIC_RULES[0]
    idle = svc._row(rule, "NVDA", _summary(0, None, 10000.0, 9000.0))
    assert (idle.no_trade, idle.note, idle.against_holding) == (True, "No trade in this period.", None)
    # Still in a trade opened in the period: that is a trade.
    holding = svc._row(rule, "NVDA", _summary(0, SimpleNamespace(), 10400.0, 9000.0))
    assert (holding.no_trade, holding.note, holding.against_holding) == (False, None, "above")
    below = svc._row(rule, "NVDA", _summary(3, None, 8000.0, 9000.0))
    line = svc.count_line("NVDA", [idle, holding, below], date(2025, 6, 24), SESSION)
    assert line == ("3 published rules on NVDA, Jun 24, 2025 to Dec 24, 2026: 1 ended above holding, 1 below, "
                    "1 had no trade in this period.")


def test_an_old_sqlite_table_is_rebuilt_with_periods():
    """Locally (SQLite cannot drop a constraint) a table still in the
    pre-M2a shape is created again; it is a one-session cache."""
    engine = create_engine("sqlite://", future=True)
    Base.metadata.create_all(engine)
    with engine.begin() as c:
        c.execute(text("DROP TABLE classic_rule_tables"))
        c.execute(text("CREATE TABLE classic_rule_tables (id INTEGER PRIMARY KEY, symbol VARCHAR(16) NOT NULL, "
                       "session_date DATE NOT NULL, rules_version VARCHAR(255) NOT NULL, \"table\" JSON NOT NULL, "
                       "computed_at DATETIME NOT NULL, CONSTRAINT uq_classic_rule_table UNIQUE (symbol, session_date))"))
    run_startup_migrations(engine)
    run_startup_migrations(engine)
    with engine.connect() as c:
        assert "period" in {col["name"] for col in inspect(c).get_columns("classic_rule_tables")}
    engine.dispose()


# ── the 18-month table, pinned ───────────────────────────────────────────────

GOLDEN_18M = os.path.join(os.path.dirname(__file__), "fixtures", "classic_rules_18m.json")


def test_the_18_month_table_is_pinned(world):
    """`fixtures/classic_rules_18m.json` holds NVDA's 18-month table on the
    synthetic bars as this PR computed it. Compared to 1 part in 10^9 on any
    machine, and bit for bit on the machine that wrote it (see
    test_engine_golden). Rewrite only on purpose:
    CLASSIC_RULES_GOLDEN_WRITE=1 pytest tests/test_classic_rules.py -k pinned"""
    from tests.engine_golden_cases import environment
    from tests.test_engine_golden import _differences

    body = ask(world, "NVDA").json()
    body.pop("computed_at")
    exact = hashlib.sha256(json.dumps(body, sort_keys=True).encode()).hexdigest()
    if os.environ.get("CLASSIC_RULES_GOLDEN_WRITE"):
        with open(GOLDEN_18M, "w") as f:
            json.dump({"env": environment(), "exact": exact, "view": body}, f, indent=1, sort_keys=True)
            f.write("\n")
    with open(GOLDEN_18M) as f:
        want = json.load(f)
    out = []
    _differences(body, want["view"], "view", out)
    assert not out, out[:10]
    if environment() == want["env"]:
        assert exact == want["exact"]
