"""Slice L5 — the classic-rules table: every published rule on one stock.

Synthetic bars (tests/engine_golden_cases.seed_bars) under real tickers;
provider requests are counted and answered with nothing. The clock is
Thursday 2026-12-24 after the close (an early close), so the session is
Dec 24.
"""
from __future__ import annotations

import asyncio
import time
from datetime import date, datetime, timezone
from types import SimpleNamespace

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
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

    def counted(symbol, session):
        w.computed.append(symbol)
        return real(symbol, session)

    monkeypatch.setattr(svc, "compute_sync", counted)
    app.dependency_overrides[get_db] = lambda: maker()
    app.dependency_overrides[get_current_user_or_anonymous] = lambda: SimpleNamespace(id="user-1")
    w.client = TestClient(app)
    yield w
    app.dependency_overrides.pop(get_db, None)
    app.dependency_overrides.pop(get_current_user_or_anonymous, None)
    engine.dispose()


def ask(w, symbol):
    return w.client.post("/api/classic-rules", json={"symbol": symbol})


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
    assert body["count_line"] == (f"6 published rules on NVDA, {svc.when(date.fromisoformat(body['first_date']))} "
                                  f"to Dec 24, 2026: {above} ended above holding, {below} below.")
    assert body["first_date"].startswith("2016-12") and (body["transaction_cost_bps"], body["slippage_bps"]) == (5, 5)
    # No ranking: the same order whatever the results.
    endings = [r["ending_value"] for r in body["rows"]]
    assert endings != sorted(endings) or endings != sorted(endings, reverse=True) or len(set(endings)) == 1
    for word in ("best", "worst", "winner", "recommend", "should"):
        assert word not in str(body).lower()


@pytest.mark.parametrize("symbol", ["NVDA", "AAPL", "MSFT"])
def test_each_row_is_a_hand_run_of_the_engine(world, symbol):
    """Done when: every rule's figures match a run of the engine on the same
    rule, period, money and costs, for three stocks."""
    body = ask(world, symbol).json()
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
        if strategy.strategy_type == "custom_build":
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
    assert [r["status"] for r in rows].count("could_not_run") == 2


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
    assert len(DROPPED) == 6 and all(d["rule"] and d["reason"] for d in DROPPED)
    names = " ".join(d["rule"] for d in DROPPED)
    for left_out in ("Golden cross", "Squeeze", "MACD", "12-month momentum", "Turtle", "ADX"):
        assert left_out in names
