"""Paper trading bots (K3a): the ledger, the job and the routes.

The price series are synthetic but stored as the provider stores them: three
years of sessions on the exchange calendar, raw open/high/low/close, the
adjusted close worked back from today the way the provider does it (splits
and dividends), `split_coefficient` on a split's date and `dividend_amount`
on an ex-date. No real series is checked in, and no test reaches a provider.

What these pin:
  - replay equals backtest: judged day by day, each of the four rules trades
    on the same dates, in the same direction, as the engine's trade log over
    the same span, and ends where the backtest ends (to the sale-cost
    rounding when there are no dividends; the measured dividend gap otherwise);
  - the bot's holding on a session is `current_weights` of a backtest ending
    that session;
  - splits and dividends; a stale bar skipped then caught up in order with the
    same result; two runs of one session write one day and one fill; weekends
    and holidays judge nothing; ten sessions without bars pause the bot;
  - the limit of three, ownership, refused symbols and rules, no `backtests`
    row from judging or the detail route, and the job's sync entry point.
"""
from __future__ import annotations

import asyncio
import inspect
import logging
from datetime import date, datetime, timedelta
from typing import Any, Dict, List, Optional
from zoneinfo import ZoneInfo

import numpy as np
import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine, func, select
from sqlalchemy.orm import Session, sessionmaker
from sqlalchemy.pool import StaticPool

from app.api.deps import get_current_user
from app.db.migrations import run_startup_migrations
from app.db.session import Base, get_db
from app.main import app
from app.models.backtest import BacktestRecord
from app.models.paper_bot import PaperBot, PaperBotDay, PaperBotFill
from app.models.price_bar import PriceBar
from app.services import paper_bots as svc
from app.services.backtester.engine import BacktestEngine
from app.services.market_calendar import is_trading_day
from app.services.market_data import MarketDataService
from app.services.price_cache_service import PriceCacheService

ET = ZoneInfo("America/New_York")
FIRST_DAY = date(2023, 1, 3)


# ── Fixtures ─────────────────────────────────────────────────────────────────

@pytest.fixture
def db() -> Session:
    """One shared connection: TestClient runs routes on another thread, and an
    in-memory SQLite database is per connection."""
    engine = create_engine("sqlite://", connect_args={"check_same_thread": False},
                           poolclass=StaticPool, future=True)
    Base.metadata.create_all(bind=engine)
    run_startup_migrations(engine)
    session = sessionmaker(bind=engine, autoflush=False, autocommit=False, future=True)()
    try:
        yield session
    finally:
        session.close()
        engine.dispose()


@pytest.fixture(autouse=True)
def offline(monkeypatch):
    """No provider: history and the last close are what is stored."""
    calls: List[str] = []

    async def no_history(self, db, symbol, required_from, required_through=None, force=False):
        return None

    async def no_top_up(self, db, symbol):
        calls.append(symbol)

    monkeypatch.setattr(PriceCacheService, "ensure_history", no_history)
    monkeypatch.setattr(MarketDataService, "ensure_last_close", no_top_up)
    return calls


def sessions(n: int, start: date = FIRST_DAY) -> List[date]:
    out, d = [], start
    while len(out) < n:
        if is_trading_day(d):
            out.append(d)
        d += timedelta(days=1)
    return out


def store(db: Session, symbol: str, n: int = 780, seed: int = 7, split_at: Optional[int] = None,
          ratio: float = 4.0, dividend_every: Optional[int] = None, dividend: float = 0.9,
          start: date = FIRST_DAY) -> List[date]:
    """`n` sessions of a stock that trends up and down (so every rule trades),
    stored as the provider stores bars. Returns the session dates."""
    days = sessions(n, start)
    rng = np.random.default_rng(seed)
    drift = 0.0012 * np.sin(np.arange(n) / 45.0)              # regimes up and down
    value = 100.0 * np.exp(np.cumsum(drift + rng.normal(0, 0.017, n)))
    raw = value.copy()
    if split_at is not None:
        raw[:split_at] *= ratio                                 # before the split, more per share
    split = np.ones(n)
    if split_at is not None:
        split[split_at] = ratio
    divs = np.zeros(n)
    if dividend_every:
        divs[dividend_every::dividend_every] = dividend
    # Adjusted close, worked back from today: each later split divides, each
    # later dividend scales by (1 - dividend / previous close).
    factor = np.ones(n)
    running = 1.0
    for t in range(n - 1, -1, -1):
        factor[t] = running
        if split[t] != 1.0:
            running /= split[t]
        if divs[t] and t > 0:
            running *= 1 - divs[t] / raw[t - 1]
    adjusted = raw * factor
    opens = raw * (1 + rng.normal(0, 0.004, n))
    for i, d in enumerate(days):
        db.add(PriceBar(
            symbol=symbol, trading_date=d, open=float(opens[i]),
            high=float(max(opens[i], raw[i]) * 1.008), low=float(min(opens[i], raw[i]) * 0.992),
            close=float(raw[i]), adjusted_close=float(adjusted[i]), volume=1_000_000,
            dividend_amount=float(divs[i]), split_coefficient=float(split[i]),
            source="test", fetched_at=datetime(2026, 1, 1),
        ))
    db.commit()
    return days


PARAMS = {
    "moving_average_filter": {"window": 50},
    "moving_average_crossover": {"fast_window": 20, "slow_window": 60},
    "rsi_mean_reversion": {"window": 14, "buy_below": 35, "sell_above": 60},
    "breakout": {"entry_window": 30, "exit_window": 15},
}


def make_bot(db: Session, symbol: str, rule: str, first: date, user_id: str = "user-1",
             cash: float = 10_000.0) -> PaperBot:
    strategy = svc.build_strategy(symbol, rule, svc.clean_params(rule, PARAMS[rule]), first, cash)
    bot = svc.new_bot(user_id, symbol, strategy, cash, first)
    db.add(bot)
    db.commit()
    return bot


def judge(db: Session, bot: PaperBot, target: date) -> Dict[str, Any]:
    return asyncio.run(svc.judge_bot(BacktestEngine(), db, db.get(PaperBot, bot.id), target))


def replay(db: Session, bot: PaperBot, days: List[date]) -> None:
    for day in days:
        judge(db, bot, day)


def fills(db: Session, bot: PaperBot) -> List[PaperBotFill]:
    return db.execute(select(PaperBotFill).where(PaperBotFill.bot_id == bot.id)
                      .order_by(PaperBotFill.session_date)).scalars().all()


def day_rows(db: Session, bot: PaperBot) -> List[PaperBotDay]:
    return db.execute(select(PaperBotDay).where(PaperBotDay.bot_id == bot.id)
                      .order_by(PaperBotDay.session_date)).scalars().all()


def backtest(db: Session, bot: PaperBot, start: date, end: date):
    from app.schemas.strategy import StrategyJSON
    strategy = StrategyJSON.model_validate(bot.rule).model_copy(
        update={"start_date": start, "end_date": end, "initial_capital": bot.starting_cash})
    return asyncio.run(BacktestEngine().run(db, strategy, persist=False))


def trades_of(result) -> List[tuple]:
    """The engine's trade log as (date, side), without the open trade it
    closes artificially on the last day."""
    out = []
    last = result.equity_curve[-1].date
    for t in result.trade_log:
        out.append((t.entry_date, "buy"))
        if not (t.exit_date == last and result.current_weights and max(result.current_weights.values()) > 0):
            out.append((t.exit_date, "sell"))
    return out


# ── Replay equals backtest ──────────────────────────────────────────────────

@pytest.mark.parametrize("rule", svc.RULES)
def test_replayed_day_by_day_each_rule_trades_and_ends_as_the_backtest(db, rule):
    days = store(db, "TEST")
    first, judged = days[400], days[400:640]
    bot = make_bot(db, "TEST", rule, first)
    replay(db, bot, judged)

    result = backtest(db, bot, first, judged[-1])
    got = [(f.session_date, f.side) for f in fills(db, bot)]
    assert got == trades_of(result)
    assert len(got) >= 2, "the series should make every rule trade"
    rows = day_rows(db, bot)
    assert [r.session_date for r in rows] == judged
    # No dividends: the same to within the sale-cost rounding (module doc of
    # paper_bots): 0.1% of the day's move on each sale day.
    assert rows[-1].value == pytest.approx(result.equity_curve[-1].value, rel=2e-4)


@pytest.mark.parametrize("rule", svc.RULES)
def test_the_holding_on_a_session_is_current_weights_of_a_backtest_ending_then(db, rule):
    days = store(db, "TEST")
    first = days[400]
    bot = make_bot(db, "TEST", rule, first)
    hold = asyncio.run(svc.holdings(BacktestEngine(), db, bot, days[560]))
    for session in days[401:561:16]:     # a backtest needs two sessions
        result = backtest(db, bot, first, session)
        assert bool(hold.loc[session]) == (result.current_weights["TEST"] > 0), session


def test_with_dividends_the_bot_trails_the_backtest_by_the_reinvestment_only(db):
    days = store(db, "DIVY", dividend_every=63, dividend=0.9)
    first, judged = days[400], days[400:700]
    bot = make_bot(db, "DIVY", "moving_average_filter", first)
    replay(db, bot, judged)
    result = backtest(db, bot, first, judged[-1])
    assert [(f.session_date, f.side) for f in fills(db, bot)] == trades_of(result)
    bot_value, engine_value = day_rows(db, bot)[-1].value, result.equity_curve[-1].value
    gap = bot_value / engine_value - 1
    # Measured: the bot holds each dividend as cash, the backtest compounds it.
    # Four ~0.9% dividends over the span, only those while holding count.
    assert -0.02 < gap < 0.002, gap


# ── Splits and dividends ────────────────────────────────────────────────────

def _split_day(db: Session, holding: bool) -> int:
    """An index in 470-600 where the 50-day filter is held (or not) on the
    session before and the session of a split. A split stored in the series
    does not change its adjusted closes, so the holdings are the same with or
    without it; they are read here from an unsplit copy."""
    days = store(db, "PLAIN")
    plain = make_bot(db, "PLAIN", "moving_average_filter", days[400], user_id="probe")
    hold = asyncio.run(svc.holdings(BacktestEngine(), db, plain, days[620]))
    for i in range(470, 600):
        if bool(hold.loc[days[i - 1]]) == holding and bool(hold.loc[days[i]]) == holding:
            return i
    raise AssertionError("no such day in the series")


def test_a_split_while_holding_multiplies_the_shares_and_the_value_stays_continuous(db):
    at = _split_day(db, holding=True)
    days = store(db, "SPLT", split_at=at, ratio=4.0)
    bot = make_bot(db, "SPLT", "moving_average_filter", days[400])
    replay(db, bot, days[400:620])
    rows = {r.session_date: r for r in day_rows(db, bot)}
    before, on = rows[days[at - 1]], rows[days[at]]
    assert before.shares > 0 and on.desired == "in"
    assert on.shares == pytest.approx(before.shares * 4.0)
    assert on.held_shares == pytest.approx(before.held_shares * 4.0)
    # The value moves with the stock's own day, not fourfold.
    assert 0.9 < on.value / before.value < 1.1
    assert 0.9 < on.held_value / before.held_value < 1.1
    result = backtest(db, bot, days[400], days[619])
    assert [(f.session_date, f.side) for f in fills(db, bot)] == trades_of(result)
    assert rows[days[619]].value == pytest.approx(result.equity_curve[-1].value, rel=2e-4)


def test_a_split_while_in_cash_changes_nothing(db):
    at = _split_day(db, holding=False)
    days = store(db, "SPLT", split_at=at, ratio=4.0)
    bot = make_bot(db, "SPLT", "moving_average_filter", days[400])
    replay(db, bot, days[400:620])
    rows = {r.session_date: r for r in day_rows(db, bot)}
    before, on = rows[days[at - 1]], rows[days[at]]
    assert before.shares == 0 and on.shares == 0 and on.cash == before.cash
    assert on.held_shares == pytest.approx(before.held_shares * 4.0)
    result = backtest(db, bot, days[400], days[619])
    assert [(f.session_date, f.side) for f in fills(db, bot)] == trades_of(result)


def test_a_dividend_while_holding_adds_cash_on_its_ex_date(db):
    days = store(db, "DIVY", dividend_every=63, dividend=0.9)
    bot = make_bot(db, "DIVY", "moving_average_filter", days[400])
    replay(db, bot, days[400:700])
    rows = {r.session_date: r for r in day_rows(db, bot)}
    paid = 0
    for i in range(401, 700):
        prev, cur = rows[days[i - 1]], rows[days[i]]
        if i % 63 == 0 and prev.shares > 0 and cur.desired == "in":
            assert cur.cash == pytest.approx(prev.cash + prev.shares * 0.9)
            assert cur.value == pytest.approx(cur.cash + cur.shares * cur.close)
            paid += 1
        if i % 63 == 0:
            assert cur.held_cash == pytest.approx(prev.held_cash + prev.held_shares * 0.9)
    assert paid >= 1


# ── Stale bars, idempotency, calendar, pausing ──────────────────────────────

def test_a_stale_bar_is_skipped_then_caught_up_in_order_with_the_same_result(db):
    days = store(db, "TEST")
    on_time = make_bot(db, "TEST", "moving_average_crossover", days[400], user_id="a")
    late = make_bot(db, "TEST", "moving_average_crossover", days[400], user_id="b")
    replay(db, on_time, days[400:500])

    # The late bot meets days 450-452 before their bars are stored.
    hidden = db.execute(select(PriceBar).where(PriceBar.symbol == "TEST",
                                               PriceBar.trading_date.in_(days[450:453]))).scalars().all()
    saved = [{c.name: getattr(b, c.name) for c in PriceBar.__table__.columns if c.name != "id"} for b in hidden]
    for b in hidden:
        db.delete(b)
    db.commit()
    replay(db, late, days[400:453])
    assert db.get(PaperBot, late.id).last_judged_session == days[449]
    # A later session with a bar is not judged ahead of the missing one.
    db.add(PriceBar(**{**saved[0], "trading_date": days[450]}))
    db.commit()
    judge(db, late, days[452])
    assert db.get(PaperBot, late.id).last_judged_session == days[450]
    for row in saved[1:]:
        db.add(PriceBar(**row))
    db.commit()
    judge(db, late, days[499])

    a, b = day_rows(db, on_time), day_rows(db, late)
    assert [r.session_date for r in a] == [r.session_date for r in b]
    assert [(r.desired, round(r.value, 6)) for r in a] == [(r.desired, round(r.value, 6)) for r in b]
    assert [(f.session_date, f.side) for f in fills(db, on_time)] == [(f.session_date, f.side) for f in fills(db, late)]


def test_two_runs_of_one_session_write_one_day_and_one_fill(db):
    days = store(db, "TEST")
    bot = make_bot(db, "TEST", "moving_average_filter", days[400])
    replay(db, bot, days[400:450])
    target = next(f.session_date for f in fills(db, bot))
    # A second process judging a session already written: the unique key holds.
    bot_row = db.get(PaperBot, bot.id)
    bar = db.execute(select(PriceBar).where(PriceBar.symbol == "TEST", PriceBar.trading_date == target)).scalar_one()
    assert svc._judge_session(db, bot_row, target, bar, True, None) is False
    assert db.execute(select(func.count()).select_from(PaperBotDay)
                      .where(PaperBotDay.bot_id == bot.id, PaperBotDay.session_date == target)).scalar() == 1
    assert db.execute(select(func.count()).select_from(PaperBotFill)
                      .where(PaperBotFill.bot_id == bot.id, PaperBotFill.session_date == target)).scalar() == 1
    # And a whole run repeated changes nothing.
    count = len(day_rows(db, bot))
    judge(db, bot, days[449])
    assert len(day_rows(db, bot)) == count


def test_a_weekend_and_a_holiday_judge_nothing(db):
    # 2025-07-04 (Friday) is a holiday; 2025-07-05/06 a weekend.
    days = store(db, "TEST", n=780, start=date(2022, 9, 1))
    assert date(2025, 7, 4) not in days
    july3 = date(2025, 7, 3)
    bot = make_bot(db, "TEST", "moving_average_filter", days[days.index(july3) - 5])
    judge(db, bot, july3)
    count = len(day_rows(db, bot))
    for target in (date(2025, 7, 4), date(2025, 7, 5), date(2025, 7, 6)):
        judge(db, bot, target)
        assert len(day_rows(db, bot)) == count
    from app.services.price_data_service import last_completed_session
    assert last_completed_session(datetime(2025, 7, 5, 9, 0, tzinfo=ET)) == july3
    assert last_completed_session(datetime(2025, 7, 7, 8, 0, tzinfo=ET)) == july3


def test_ten_sessions_without_bars_pause_the_bot_with_a_reason(db):
    days = store(db, "GONE", n=500)
    bot = make_bot(db, "GONE", "moving_average_filter", days[450])
    replay(db, bot, days[450:500])
    later = svc.sessions_after(days[-1], days[-1] + timedelta(days=30))
    judge(db, bot, later[8])                      # nine sessions behind: waits
    assert db.get(PaperBot, bot.id).status == "running"
    judge(db, bot, later[9])                      # ten: paused
    paused = db.get(PaperBot, bot.id)
    assert paused.status == "paused" and "No prices for GONE" in paused.reason


def test_the_first_session_is_todays_close_when_deployed_before_it(db):
    assert svc.first_session_for(datetime(2026, 12, 28, 10, 0, tzinfo=ET)) == date(2026, 12, 28)
    assert svc.first_session_for(datetime(2026, 12, 28, 7, 0, tzinfo=ET)) == date(2026, 12, 28)
    assert svc.first_session_for(datetime(2026, 12, 28, 16, 5, tzinfo=ET)) == date(2026, 12, 29)
    assert svc.first_session_for(datetime(2026, 12, 26, 12, 0, tzinfo=ET)) == date(2026, 12, 28)  # Saturday


def test_holding_on_the_first_judged_close_buys_then(db):
    days = store(db, "TEST")
    bot = make_bot(db, "TEST", "moving_average_filter", days[400])
    hold = asyncio.run(svc.holdings(BacktestEngine(), db, bot, days[400]))
    judge(db, bot, days[400])
    first = day_rows(db, bot)[0]
    if bool(hold.loc[days[400]]):
        assert first.shares > 0 and fills(db, bot)[0].session_date == days[400]
    else:
        assert first.shares == 0 and not fills(db, bot)


def test_the_next_open_is_recorded_beside_a_fill_once_known(db):
    days = store(db, "TEST")
    bot = make_bot(db, "TEST", "moving_average_filter", days[400])
    replay(db, bot, days[400:500])
    rows = fills(db, bot)
    opens = {b.trading_date: b.open for b in db.execute(select(PriceBar).where(PriceBar.symbol == "TEST")).scalars()}
    for f in rows:
        nxt = days[days.index(f.session_date) + 1]
        if nxt <= days[499]:
            assert f.next_open == pytest.approx(opens[nxt])
        else:
            assert f.next_open is None


def test_judging_stores_no_backtests_row(db):
    days = store(db, "TEST")
    bot = make_bot(db, "TEST", "breakout", days[400])
    replay(db, bot, days[400:430])
    asyncio.run(svc.judge_all(BacktestEngine(), MarketDataService(), db, days[440]))
    assert db.execute(select(func.count()).select_from(BacktestRecord)).scalar() == 0


def test_the_job_tops_up_a_behind_symbol_once_and_judges_every_bot(db, offline):
    days = store(db, "TEST", n=500)
    a = make_bot(db, "TEST", "moving_average_filter", days[450], user_id="a")
    b = make_bot(db, "TEST", "breakout", days[450], user_id="b")
    target = svc.sessions_after(days[-1], days[-1] + timedelta(days=5))[0]   # one past the stored bars
    totals = asyncio.run(svc.judge_all(BacktestEngine(), MarketDataService(), db, target))
    # The job asks once for the symbol; the engine also asks, throttled inside
    # the price service. Only the one symbol is ever asked for.
    assert set(offline) == {"TEST"}
    assert totals["bots"] == 2 and totals["judged"] == 2 * 50 and totals["waiting"] == 2
    assert db.get(PaperBot, a.id).last_judged_session == days[-1] == db.get(PaperBot, b.id).last_judged_session


# ── The job's entry point ───────────────────────────────────────────────────

def test_the_job_entry_point_is_sync_and_logs_failures_with_a_traceback(monkeypatch, caplog):
    from app.jobs import paper_bot_job

    assert not inspect.iscoroutinefunction(paper_bot_job.judge_paper_bots)

    async def boom(now=None):
        raise RuntimeError("database gone")

    monkeypatch.setattr(paper_bot_job, "_judge_paper_bots_async", boom)
    with caplog.at_level(logging.ERROR, logger="livermore.paper_bots"):
        result = paper_bot_job.judge_paper_bots()
    assert result["errors"] == 1
    record = next(r for r in caplog.records if r.name == "livermore.paper_bots")
    assert record.exc_info is not None


def test_the_job_is_scheduled_three_times_in_new_york_time():
    import pathlib
    from app.jobs.paper_bot_job import PAPER_BOT_SCHEDULE
    assert PAPER_BOT_SCHEDULE == (
        ("paper_bots_evening", "mon-fri", 18, 30),
        ("paper_bots_late", "mon-fri", 21, 30),
        ("paper_bots_catch_up", "tue-sat", 8, 0),
    )
    source = (pathlib.Path(__file__).parents[1] / "app" / "main.py").read_text()
    block = source[source.index("PAPER_BOT_SCHEDULE"):source.index("scheduler.start()")]
    assert 'timezone="America/New_York"' in block and "max_instances=1" in block
    assert "if get_settings().paper_bots_enabled else ()" in block


@pytest.fixture
def switched_off(monkeypatch):
    from app.core import config
    monkeypatch.setattr(config.get_settings(), "paper_bots_enabled", False)


def test_switched_off_the_job_judges_nothing(db, switched_off, monkeypatch):
    from app.jobs import paper_bot_job

    async def must_not_run(now=None):
        raise AssertionError("judged while switched off")

    monkeypatch.setattr(paper_bot_job, "_judge_paper_bots_async", must_not_run)
    assert paper_bot_job.judge_paper_bots()["switched_off"] == 1


def test_switched_on_the_job_runs(monkeypatch):
    from app.core import config
    from app.jobs import paper_bot_job
    monkeypatch.setattr(config.get_settings(), "paper_bots_enabled", True)
    ran = []

    async def runs(now=None):
        ran.append(True)
        return {"bots": 0, "judged": 0, "waiting": 0, "errors": 0}

    monkeypatch.setattr(paper_bot_job, "_judge_paper_bots_async", runs)
    paper_bot_job.judge_paper_bots()
    assert ran == [True]


# ── Routes ──────────────────────────────────────────────────────────────────

@pytest.fixture
def api(db: Session, make_user):
    users = {"a": make_user(email="bots-a@test.com"), "b": make_user(email="bots-b@test.com")}
    current = {"user": users["a"]}

    def _db():
        yield db

    app.dependency_overrides[get_db] = _db
    app.dependency_overrides[get_current_user] = lambda: current["user"]

    class Api:
        client = TestClient(app)

        def as_user(self, key: str) -> None:
            current["user"] = users[key]

    yield Api()
    app.dependency_overrides.pop(get_db, None)
    app.dependency_overrides.pop(get_current_user, None)


def _deploy(api, symbol: str = "TEST", rule: str = "moving_average_filter", **extra):
    return api.client.post("/api/paper-bots", json={"symbol": symbol, "rule": rule,
                                                     "params": PARAMS.get(rule, {}), **extra})


def test_deploy_list_detail_seen_stop_delete(db, api):
    days = store(db, "TEST")
    r = _deploy(api, starting_cash=25_000)
    assert r.status_code == 201, r.text
    bot_id = r.json()["id"]
    assert r.json()["status"] == "running" and r.json()["rule_in_words"].startswith("Hold TEST while its close")

    # Judge it over stored sessions (its first session is moved into the data).
    bot = db.get(PaperBot, bot_id)
    bot.first_session = days[400]
    db.commit()
    replay(db, bot, days[400:520])

    listing = api.client.get("/api/paper-bots").json()
    assert listing["max_running"] == 3 and listing["running"] == 1
    assert listing["unseen_fills"] == len(fills(db, bot)) > 0
    summary = listing["bots"][0]
    assert summary["last_judged_session"] == days[519].isoformat()
    assert summary["value"] == pytest.approx(day_rows(db, bot)[-1].value)

    before = db.execute(select(func.count()).select_from(BacktestRecord)).scalar()
    detail = api.client.get(f"/api/paper-bots/{bot_id}").json()
    assert db.execute(select(func.count()).select_from(BacktestRecord)).scalar() == before == 0
    assert len(detail["days"]) == 120 and detail["fills"]
    assert detail["costs_paid"] == pytest.approx(sum(f.cost for f in fills(db, bot)))
    comparison = detail["comparison"]
    assert comparison["bot_value"] == pytest.approx(detail["value"])
    assert comparison["backtest_value"] == pytest.approx(comparison["bot_value"], rel=2e-4)
    assert "reinvests them" in comparison["note"] and "reinvests them" in detail["fill_basis"]
    assert "0.1% of the proceeds on a sale" in comparison["note"]
    # The app's date style, as every other date on the bot's page.
    first, last = days[400], days[519]
    assert comparison["note"].startswith(
        f"The backtest of this rule from {first.strftime('%b')} {first.day}, {first.year} "
        f"to {last.strftime('%b')} {last.day}, {last.year} ends at $")
    assert first.isoformat() not in comparison["note"]

    assert api.client.post(f"/api/paper-bots/{bot_id}/seen").status_code == 204
    assert api.client.get("/api/paper-bots").json()["unseen_fills"] == 0

    stopped = api.client.post(f"/api/paper-bots/{bot_id}/stop").json()
    assert stopped["status"] == "stopped"
    asyncio.run(svc.judge_all(BacktestEngine(), MarketDataService(), db, days[600]))
    assert db.get(PaperBot, bot_id).last_judged_session == days[519]     # judges no more

    assert api.client.delete(f"/api/paper-bots/{bot_id}").status_code == 204
    assert db.get(PaperBot, bot_id) is None
    assert not db.execute(select(PaperBotDay).where(PaperBotDay.bot_id == bot_id)).first()


def test_switched_off_deploy_is_a_503_and_the_ledger_stays_readable(db, api, monkeypatch):
    from app.core import config
    store(db, "TEST", n=300)
    bot_id = _deploy(api).json()["id"]
    monkeypatch.setattr(config.get_settings(), "paper_bots_enabled", False)
    r = _deploy(api)
    assert r.status_code == 503 and r.json()["detail"] == "Paper bots are switched off."
    assert api.client.get("/api/paper-bots").status_code == 200
    assert api.client.get(f"/api/paper-bots/{bot_id}").status_code == 200
    assert api.client.post(f"/api/paper-bots/{bot_id}/seen").status_code == 204
    assert api.client.post(f"/api/paper-bots/{bot_id}/stop").status_code == 200
    assert api.client.delete(f"/api/paper-bots/{bot_id}").status_code == 204


def test_at_most_three_running_bots_then_a_402_with_a_plain_reason(db, api):
    store(db, "TEST", n=300)
    ids = [_deploy(api).json()["id"] for _ in range(3)]
    r = _deploy(api)
    assert r.status_code == 402
    entitlement = r.json()["detail"]["entitlement"]
    assert entitlement["code"] == "paper_bots_limit_reached"
    assert entitlement["detail"] == "You have 3 running bots, the most allowed. Stop one to deploy another."
    api.client.post(f"/api/paper-bots/{ids[0]}/stop")
    assert _deploy(api).status_code == 201


def test_another_user_cannot_read_stop_or_delete_a_bot(db, api):
    store(db, "TEST", n=300)
    bot_id = _deploy(api).json()["id"]
    api.as_user("b")
    assert api.client.get(f"/api/paper-bots/{bot_id}").status_code == 404
    assert api.client.post(f"/api/paper-bots/{bot_id}/stop").status_code == 404
    assert api.client.post(f"/api/paper-bots/{bot_id}/seen").status_code == 404
    assert api.client.delete(f"/api/paper-bots/{bot_id}").status_code == 404
    assert api.client.get("/api/paper-bots").json()["bots"] == []
    assert db.get(PaperBot, bot_id).status == "running"


@pytest.mark.parametrize("symbol", ["BRK.B", "600519.SS", "^GSPC", "BTCUSD", "SHOP.TO", "AB1"])
def test_a_non_us_or_dotted_symbol_is_refused(db, api, symbol):
    r = _deploy(api, symbol=symbol)
    assert r.status_code == 400 and "US stocks and ETFs only" in r.json()["detail"]


def test_a_symbol_the_symbol_table_says_is_foreign_is_refused(db, api):
    from app.models.symbol import SymbolCache
    db.add(SymbolCache(symbol="SHOP", name="Shopify", region="Canada", currency="CAD"))
    db.commit()
    r = _deploy(api, symbol="SHOP")
    assert r.status_code == 400 and "not listed in the US" in r.json()["detail"]


@pytest.mark.parametrize("body,message", [
    ({"rule": "momentum_rotation"}, "is not one of the rules"),
    ({"rule": "moving_average_filter", "params": {"window": 2}}, "between 5 and 400"),
    ({"rule": "moving_average_crossover", "params": {"fast_window": 60, "slow_window": 50}}, "fast average"),
    ({"rule": "breakout", "params": {"stop_pct": 5}}, "Unknown settings"),
])
def test_a_rule_outside_the_four_or_out_of_range_is_refused(db, api, body, message):
    store(db, "TEST", n=300)
    r = api.client.post("/api/paper-bots", json={"symbol": "TEST", "params": {}, **body})
    assert r.status_code == 400 and message in r.json()["detail"]


def test_a_symbol_with_no_price_history_is_refused(db, api):
    r = _deploy(api, symbol="ZZZZ")
    assert r.status_code == 400 and "no price history" in r.json()["detail"]


def test_starting_cash_is_bounded(db, api):
    store(db, "TEST", n=300)
    assert _deploy(api, starting_cash=999).status_code == 422
    assert _deploy(api, starting_cash=1_000_001).status_code == 422


def test_nothing_is_written_to_position_states(db):
    from app.models.position_state import PositionState
    days = store(db, "TEST")
    bot = make_bot(db, "TEST", "moving_average_filter", days[400])
    replay(db, bot, days[400:450])
    assert db.execute(select(func.count()).select_from(PositionState)).scalar() == 0


def test_email_is_off_by_default():
    from app.core.config import Settings
    assert Settings().paper_bot_email_enabled is False


# ── K3b: the summary carries the held line and what a bot is waiting on ─────

def test_the_summary_carries_the_held_value_and_its_change(db, api):
    days = store(db, "TEST")
    bot_id = _deploy(api).json()["id"]
    bot = db.get(PaperBot, bot_id)
    bot.first_session = days[400]
    db.commit()
    replay(db, bot, days[400:450])
    row = api.client.get("/api/paper-bots").json()["bots"][0]
    last = day_rows(db, bot)[-1]
    assert row["held_value"] == pytest.approx(last.held_value)
    assert row["held_change"] == pytest.approx(last.held_value / 10_000 - 1)


def test_a_new_bot_has_no_held_line_and_waits_on_nothing_before_its_first_close(db, api, monkeypatch):
    from app.api.routes import paper_bots as routes
    store(db, "TEST", n=300)
    bot_id = _deploy(api).json()["id"]
    bot = db.get(PaperBot, bot_id)
    monkeypatch.setattr(routes, "last_completed_session", lambda: bot.first_session - timedelta(days=1))
    row = api.client.get("/api/paper-bots").json()["bots"][0]
    assert row["held_value"] is None and row["held_change"] is None and row["waiting_on"] is None


def test_a_bot_whose_first_close_has_passed_unjudged_waits_on_that_session(db, api, monkeypatch):
    from app.api.routes import paper_bots as routes
    store(db, "TEST", n=300)
    bot_id = _deploy(api).json()["id"]
    first = db.get(PaperBot, bot_id).first_session
    monkeypatch.setattr(routes, "last_completed_session", lambda: first)
    assert api.client.get("/api/paper-bots").json()["bots"][0]["waiting_on"] == first.isoformat()


def test_a_bot_judged_through_the_last_close_waits_on_nothing_and_a_stopped_one_never(db, api, monkeypatch):
    from app.api.routes import paper_bots as routes
    days = store(db, "TEST")
    bot_id = _deploy(api).json()["id"]
    bot = db.get(PaperBot, bot_id)
    bot.first_session = days[400]
    db.commit()
    replay(db, bot, days[400:420])
    monkeypatch.setattr(routes, "last_completed_session", lambda: days[419])
    assert api.client.get("/api/paper-bots").json()["bots"][0]["waiting_on"] is None
    monkeypatch.setattr(routes, "last_completed_session", lambda: days[421])
    assert api.client.get("/api/paper-bots").json()["bots"][0]["waiting_on"] == days[420].isoformat()
    api.client.post(f"/api/paper-bots/{bot_id}/stop")
    assert api.client.get("/api/paper-bots").json()["bots"][0]["waiting_on"] is None
