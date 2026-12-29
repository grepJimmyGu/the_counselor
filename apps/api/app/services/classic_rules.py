"""Slice L5: every rule in `data/classic_rules.CLASSIC_RULES`, run on one
stock over the same period with the same money and costs as the rule test.

**Period:** one of PERIODS (Slice M2a; default 18 months), ending on the
last completed session and starting that many calendar months before it (the
engine's first day is the first session on or after). Ten years of a stock is
mostly a rise, so the default looks at the recent past. It starts later for a
stock with less stored history (and `note` says so): at its first stored bar
plus WARM_UP_DAYS, so the stored history covers what the engine loads before the
test (the data check asks for 315 calendar days for a 200-day rule). What the
engine then loads is its own choice per rule type, except that this table
asks it for CUSTOM_BUILD_LOOKBACK_DAYS for `custom_build` rules (the default
252 days is about 180 sessions), so every rule's 200-day average exists on
the table's first day, whatever the period.

**Each rule:** `BacktestEngine.run(persist=False)`, so no `backtests` row is
written. The K2 summary's figures come from `result.summary`. A rule that
raises, or has no summary, is a row that says it could not run: one rule
never fails the table.

**Provider calls:** at most one per symbol (the stock and the benchmark) per
table, made before any rule runs: the whole history when the stored bars are
stale or do not reach back to the period's start, otherwise the short top-up
to the last close (throttled to once in ten minutes).
- If the stored prices are still stale after that, no rule runs and the
  answer says the date they end.
- Otherwise each rule's run finds its history stored and fresh, so it asks
  nothing more.

**Thread:** the whole table runs in a worker thread with its own event loop
and its own session (the engine's indicators are CPU work). The price
services' in-flight guards are per loop (`SingleFlight`, trap #22).
"""
from __future__ import annotations

import asyncio
import logging
import time
from datetime import date, datetime, timedelta, timezone
from typing import List, Optional

from app.data.classic_rules import CLASSIC_RULES, ClassicRule
from app.schemas.classic_rules import ClassicRulePeriod, ClassicRuleRow, ClassicRuleTest, ClassicRulesView

_log = logging.getLogger("livermore.classic_rules")

# (id, label, calendar months), in the order the phone shows them.
PERIODS = (("6m", "6 months", 6), ("1y", "1 year", 12), ("18m", "18 months", 18),
           ("3y", "3 years", 36), ("5y", "5 years", 60), ("10y", "10 years", 120))
DEFAULT_PERIOD = "18m"
MONTHS = {pid: months for pid, _, months in PERIODS}
LABELS = {pid: label for pid, label, _ in PERIODS}
STARTING_VALUE = 10000.0
BENCHMARK = "SPY"
# Calendar days of stored history a test needs before its first day: the
# 200-day rules' data check asks for 1.5 x 200 + 5 + 10 = 315; with margin.
WARM_UP_DAYS = 400
# What the engine loads before a custom_build rule's first day here: the
# moving-average rule types' own rule for a 200-day window (1.5 x 200 + 5),
# so the pullback row's 200-day average exists on day one like theirs. The
# engine's default for everyone else stays 252 (about 180 sessions).
CUSTOM_BUILD_LOOKBACK_DAYS = int(200 * 1.5) + 5
MIN_DAYS = 90
LEVEL = 0.005          # ending values within half a cent of each other are level
RULES_VERSION = ",".join(r.id for r in CLASSIC_RULES)


def _session_local():
    from app.db.session import SessionLocal
    return SessionLocal


def _price_data():
    from app.services.price_data_service import PriceDataService
    return PriceDataService()


def _engine():
    from app.services.backtester.engine import BacktestEngine
    return BacktestEngine(custom_build_lookback_days=CUSTOM_BUILD_LOOKBACK_DAYS)


def when(day: date) -> str:
    return f"{day.strftime('%b')} {day.day}, {day.year}"


def periods_offered() -> List[ClassicRulePeriod]:
    return [ClassicRulePeriod(id=pid, label=label) for pid, label, _ in PERIODS]


def months_before(day: date, months: int) -> date:
    """The same day `months` calendar months earlier, or that month's last
    day when it is shorter (Aug 31 less 6 months is Feb 28)."""
    index = day.year * 12 + day.month - 1 - months
    year, month = divmod(index, 12)
    month += 1
    for d in (day.day, 30, 29, 28):
        try:
            return date(year, month, d)
        except ValueError:
            continue
    raise ValueError(day)


def period_start(session: date, period: str) -> date:
    return months_before(session, MONTHS[period])


def strategy_body(rule: ClassicRule, symbol: str, start: date, end: date) -> dict:
    body = {
        "strategy_name": rule.sentence.format(symbol=symbol)[:200],
        "strategy_type": rule.strategy_type, "universe": [symbol], "benchmark": BENCHMARK,
        "start_date": start.isoformat(), "end_date": end.isoformat(), "initial_capital": STARTING_VALUE,
        "rebalance_frequency": "daily", "rules": rule.rules, "position_sizing": {"method": "equal_weight"},
    }
    if rule.exit_rules:
        body["exit_rules"] = rule.exit_rules
    return body


def _row(rule: ClassicRule, symbol: str, summary=None, reason: Optional[str] = None) -> ClassicRuleRow:
    base = dict(
        id=rule.id, name=rule.name, sentence=rule.sentence.format(symbol=symbol), source=rule.source,
        checked=rule.checked, differs_from_source=rule.differs, paper_bot=rule.paper_bot,
        rule_test=ClassicRuleTest(template=rule.rule_test, strategy_type=rule.strategy_type, rules=rule.rules,
                                  exit_rules=rule.exit_rules),
    )
    if summary is None:
        return ClassicRuleRow(status="could_not_run", reason=reason or "The rule could not be run.", **base)
    held = summary.held
    against = None
    # Never in the stock: the ending value is the starting cash, which says
    # nothing about the rule, so the row says so and is counted as neither.
    no_trade = summary.trades.finished == 0 and summary.open_trade is None
    if held is not None and not no_trade:
        gap = summary.rule.ending_value - held.ending_value
        against = "level" if abs(gap) < LEVEL else ("above" if gap > 0 else "below")
    return ClassicRuleRow(
        status="ran", ending_value=summary.rule.ending_value,
        held_ending_value=held.ending_value if held else None,
        largest_fall=summary.rule.largest_fall, held_largest_fall=held.largest_fall if held else None,
        trades=summary.trades.finished,
        share_of_days_in_stock=summary.share_of_days_holding, in_stock_at_end=summary.in_stock_at_end,
        against_holding=against, no_trade=no_trade,
        note="No trade in this period." if no_trade else None, **base,
    )


def count_line(symbol: str, rows: List[ClassicRuleRow], first: date, last: date) -> str:
    ran = [r for r in rows if r.status == "ran"]
    above = sum(1 for r in ran if r.against_holding == "above")
    below = sum(1 for r in ran if r.against_holding == "below")
    level = sum(1 for r in ran if r.against_holding == "level")
    idle = sum(1 for r in ran if r.no_trade)
    parts = ([f"{above} ended above holding", f"{below} below"] + ([f"{level} level"] if level else [])
             + ([f"{idle} had no trade in this period"] if idle else []))
    line = (f"{len(rows)} published {'rule' if len(rows) == 1 else 'rules'} on {symbol}, "
            f"{when(first)} to {when(last)}: " + ", ".join(parts) + ".")
    missing = len(rows) - len(ran)
    if missing:
        line += f" {missing} could not run."
    return line


async def _bring_up_to_date(db, symbol: str, required_from: date, session: date) -> None:
    """At most one provider request for `symbol`: the whole history when what
    is stored is stale or does not reach `required_from` (it brings the last
    bars too), otherwise the short top-up to the last close (itself skipped
    when current, and throttled to once in ten minutes)."""
    prices = _price_data()
    cache = prices.cache_svc
    latest, earliest = cache.get_latest_date(db, symbol), cache.get_earliest_date(db, symbol)
    if cache.is_stale(latest, session) or earliest is None or earliest > required_from:
        try:
            await cache.ensure_history(db, symbol, required_from, required_through=session)
        except Exception as exc:  # noqa: BLE001 — what is stored is used; the staleness check says the rest
            _log.warning("classic rules: history for %s not refreshed (%s)", symbol, type(exc).__name__)
        return
    await prices.ensure_last_close(db, symbol)   # never raises


async def _compute(symbol: str, session: date, period: str) -> ClassicRulesView:
    from sqlalchemy import func, select

    from app.models.price_bar import PriceBar
    from app.schemas.strategy import StrategyJSON

    started = time.monotonic()
    view = dict(symbol=symbol, session_date=session, starting_value=STARTING_VALUE, period=period,
                periods=periods_offered())
    wanted = period_start(session, period)
    with _session_local()() as db:
        wanted_from = wanted - timedelta(days=WARM_UP_DAYS)
        for sym in (symbol, BENCHMARK):
            await _bring_up_to_date(db, sym, wanted_from, session)
        first, latest = db.execute(select(func.min(PriceBar.trading_date), func.max(PriceBar.trading_date))
                                   .where(PriceBar.symbol == symbol)).one()
        if latest is None:
            return ClassicRulesView(status="too_little_history", message=f"Livermore has no stored prices for {symbol}.",
                                    **view)
        if _price_data().cache_svc.is_stale(latest, session):
            return ClassicRulesView(status="stale", last_date=latest, **view,
                                    message=f"Livermore's stored prices for {symbol} end on {when(latest)}, so the "
                                            f"rules were not run.")
        start = max(wanted, first + timedelta(days=WARM_UP_DAYS))
        note = None
        if start > wanted:
            note = (f"Livermore's stored prices for {symbol} begin on {when(first)}, so the test starts on "
                    f"{when(start)}, not {when(wanted)}: the rules need their averages worked out first.")
        if (session - start).days < MIN_DAYS:
            return ClassicRulesView(status="too_little_history", first_date=first, last_date=latest, **view,
                                    message=f"Too little stored history for {symbol} to test the rules.")
        engine = _engine()
        rows: List[ClassicRuleRow] = []
        first_day = last_day = None
        costs = (None, None)
        for rule in CLASSIC_RULES:
            try:
                strategy = StrategyJSON(**strategy_body(rule, symbol, start, session))
                result = await engine.run(db, strategy, persist=False)
                if result.summary is None:
                    rows.append(_row(rule, symbol, reason="The summary of this rule's test could not be worked out."))
                    continue
                rows.append(_row(rule, symbol, result.summary))
                first_day, last_day = first_day or result.summary.first_date, result.summary.last_date
                costs = (result.summary.transaction_cost_bps, result.summary.slippage_bps)
            except Exception as exc:  # one rule never fails the table
                db.rollback()
                _log.warning("classic rules: %s on %s could not run (%s: %s)", rule.id, symbol,
                             type(exc).__name__, str(exc)[:200])
                rows.append(_row(rule, symbol, reason="The test of this rule could not be run."))
    first_day, last_day = first_day or start, last_day or session
    seconds = time.monotonic() - started
    _log.warning("classic rules for %s through %s over %s: %d rules, %d ran, %.2f s", symbol, session, period,
                 len(rows), sum(1 for r in rows if r.status == "ran"), seconds)
    return ClassicRulesView(
        status="ready", rows=rows, first_date=first_day, last_date=last_day, note=note,
        count_line=count_line(symbol, rows, first_day, last_day),
        transaction_cost_bps=costs[0], slippage_bps=costs[1],
        computed_at=datetime.now(timezone.utc), **view,
    )


def compute_sync(symbol: str, session: date, period: str = DEFAULT_PERIOD) -> ClassicRulesView:
    """Entry point for `asyncio.to_thread`: its own loop, its own session."""
    return asyncio.run(_compute(symbol, session, period))


# ── storage ──────────────────────────────────────────────────────────────────


def stored(symbol: str, session: date, period: str = DEFAULT_PERIOD) -> Optional[ClassicRulesView]:
    from sqlalchemy import select

    from app.models.classic_rule_table import ClassicRuleTable

    with _session_local()() as db:
        row = db.execute(select(ClassicRuleTable).where(
            ClassicRuleTable.symbol == symbol, ClassicRuleTable.session_date == session,
            ClassicRuleTable.period == period,
            ClassicRuleTable.rules_version == RULES_VERSION)).scalar_one_or_none()
        if row is None:
            return None
        # Tables stored before periods existed are ten-year tables and carry
        # no `period`; the column says which. The offered list is today's.
        return ClassicRulesView(**{**row.table, "period": row.period, "periods": periods_offered()})


def store(view: ClassicRulesView) -> bool:
    """Keep a ready table for its session and period; drop the stock's older
    sessions (every period) and any table from another rule list. True
    when this call stored it (a second process computing the same table at
    once stores nothing)."""
    from sqlalchemy import delete, or_

    from app.models.classic_rule_table import ClassicRuleTable

    with _session_local()() as db:
        # The stock's older sessions go, and a table from another rule list
        # (an earlier deploy, same session) too, or it would block this one.
        db.execute(delete(ClassicRuleTable).where(
            ClassicRuleTable.symbol == view.symbol,
            or_(ClassicRuleTable.session_date < view.session_date,
                ClassicRuleTable.rules_version != RULES_VERSION)))
        if db.get_bind().dialect.name == "postgresql":
            from sqlalchemy.dialects.postgresql import insert
        else:
            from sqlalchemy.dialects.sqlite import insert
        stmt = insert(ClassicRuleTable).values(
            symbol=view.symbol, session_date=view.session_date, period=view.period, rules_version=RULES_VERSION,
            table=view.model_dump(mode="json"), computed_at=datetime.utcnow(),
        ).on_conflict_do_nothing(index_elements=["symbol", "session_date", "period"]).returning(ClassicRuleTable.id)
        written = db.connection().execute(stmt).first() is not None
        db.commit()
        return written
