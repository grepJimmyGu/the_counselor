"""Trade monitor (revamp B2): reminders for trades the user is watching or in.

Every five minutes in the regular session (New York time), for trades in
`trade_plans` that are watching or in_trade:

  - watching  → "entry": the entry price was reached;
  - in_trade  → "give_up" and "target", each on its own.

Each reminder fires once (`TradePlan.fired`), as an in-app notice
(`notification_banner_entries`, source_kind "trade", the trade's id in
`strategy_slug`) and an email to the trade's owner. The monitor never
changes a trade: not its state, prices or size. Livermore places no order;
the user closes the trade.

SWITCHED OFF BY DEFAULT (`trade_monitor_enabled`). While off, a run returns
before reading anything: no price fetch, no write, no email.

Signals turning against the trade (R23) are not here: they need the
server-side signals of revamp B3, which adds a "signals_against" key.

Prices are 5-minute bars from `IntradayBarService.get_bars`, which reads the
`intraday_bars` cache and fetches from the provider only when the cache is
more than two bars old, so a symbol the exit monitor fetched in the same
window is not fetched again. Bars are naive New York time; trade times are
naive UTC and are converted before comparing.

Which bars count: only bars that began after the trade was saved (watching)
or entered (in_trade). A bar is counted when its time label is at least one
bar length after that moment, which excludes a bar that straddles it whether
the provider labels bars by their start (FMP) or their end (Alpha Vantage);
the cost is up to five minutes' delay.

Trap 21: `monitor_trades` is the sync entry point; asyncio.run drives the
async core on the scheduler's thread. Trap 22: no singleton holding asyncio
primitives is touched (`IntradayBarService` holds none). Trap 20: failures
are logged with `_log.exception`.
"""
from __future__ import annotations

import asyncio
import logging
from dataclasses import dataclass
from datetime import datetime, time, timedelta, timezone
from typing import Dict, Iterable, List, Optional, Tuple
from zoneinfo import ZoneInfo

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.core.config import get_settings
from app.db.session import SessionLocal
from app.models.trade_plan import TradePlan
from app.models.user import User

_log = logging.getLogger("livermore.trade_monitor")

ET = ZoneInfo("America/New_York")
RESOLUTION = "5min"
BAR = timedelta(minutes=5)
SESSION_OPEN = time(9, 30)
SESSION_CLOSE = time(16, 0)
# Bars arrive about fifteen minutes late, so the last ones of the session
# are read up to half an hour after the close.
RUN_UNTIL = time(16, 30)
# How far back one run looks: a crossing while the monitor was off or the
# cap deferred a symbol is still found, up to this far back.
LOOKBACK = timedelta(days=1)
# A saved entry within half a cent of the price at save is "at the price".
AT_PRICE = 0.005

# Least recently checked first, across runs of this process. A plain dict:
# no asyncio primitive (trap 22).
_last_checked: Dict[str, datetime] = {}


@dataclass(frozen=True)
class Crossing:
    key: str               # entry | give_up | target
    level: float
    bar_time_et: datetime  # the bar's time label, naive New York


# ── time ─────────────────────────────────────────────────────────────────────


def utc_to_et(moment: datetime) -> datetime:
    """Naive UTC (as the tables store it) to naive New York time."""
    return moment.replace(tzinfo=timezone.utc).astimezone(ET).replace(tzinfo=None)


def et_to_utc(moment: datetime) -> datetime:
    """Naive New York time to aware UTC."""
    return moment.replace(tzinfo=ET).astimezone(timezone.utc)


def in_run_window(now_et: datetime) -> bool:
    return now_et.weekday() < 5 and SESSION_OPEN <= now_et.time() <= RUN_UNTIL


def _in_session(bar_time_et: datetime) -> bool:
    return SESSION_OPEN <= bar_time_et.time() < SESSION_CLOSE


# ── what counts as reached ───────────────────────────────────────────────────


def keys_for(trade: TradePlan) -> Tuple[str, ...]:
    if trade.state == "watching":
        return ("entry",)
    if trade.state == "in_trade":
        return ("give_up", "target")
    return ()


def anchor_et(trade: TradePlan) -> datetime:
    """The moment after which bars count, New York time."""
    moment = trade.entered_at if trade.state == "in_trade" and trade.entered_at else trade.created_at
    return utc_to_et(moment)


def reached(trade: TradePlan, key: str, high: float, low: float) -> bool:
    """Whether a bar with this high and low reached the trade's `key` price.

    Entry: above the price at save, a high at or past it; below, a low at or
    past it; at the price, the bar's range contains it. Give-up and target
    follow the side: shares or a call lose below and gain above; a put the
    other way round.
    """
    rises = trade.instrument != "put"
    if key == "entry":
        if trade.entry > trade.price_at_save + AT_PRICE:
            return high >= trade.entry
        if trade.entry < trade.price_at_save - AT_PRICE:
            return low <= trade.entry
        return low <= trade.entry <= high
    if key == "give_up":
        return low <= trade.give_up if rises else high >= trade.give_up
    if key == "target":
        return high >= trade.target if rises else low <= trade.target
    return False


def first_crossing(trade: TradePlan, key: str, bars: Iterable[Tuple[datetime, float, float]]) -> Optional[Crossing]:
    """The earliest counted bar that reached `key`. `bars` are (time label
    in New York time, high, low), oldest first."""
    earliest = anchor_et(trade) + BAR
    level = {"entry": trade.entry, "give_up": trade.give_up, "target": trade.target}[key]
    for bar_time, high, low in bars:
        if bar_time < earliest or not _in_session(bar_time):
            continue
        if reached(trade, key, high, low):
            return Crossing(key=key, level=level, bar_time_et=bar_time)
    return None


# ── the run ──────────────────────────────────────────────────────────────────


def monitor_trades() -> dict:
    """Sync entry point for the scheduler. Returns stats."""
    if not get_settings().trade_monitor_enabled:
        _log.debug("trade monitor: switched off")
        return {"enabled": False}
    return asyncio.run(run_trade_monitor())


async def run_trade_monitor(
    *, db: Optional[Session] = None, bar_service=None, now_utc: Optional[datetime] = None,
) -> dict:
    """One run. `db`, `bar_service` and `now_utc` are seams for tests."""
    stats = {"enabled": True, "in_window": False, "symbols": 0, "deferred": 0,
             "no_bars": 0, "trades": 0, "fired": 0, "emails": 0, "errors": 0}
    if not get_settings().trade_monitor_enabled:
        stats["enabled"] = False
        return stats
    now = now_utc or datetime.now(timezone.utc)
    now_et = now.astimezone(ET).replace(tzinfo=None)
    if not in_run_window(now_et):
        return stats
    stats["in_window"] = True

    owned = db is None
    db = db or SessionLocal()
    if bar_service is None:
        from app.services.intraday_bar_service import IntradayBarService
        bar_service = IntradayBarService()
    try:
        trades = db.execute(
            select(TradePlan).where(TradePlan.state.in_(("watching", "in_trade")))
        ).scalars().all()
        by_symbol: Dict[str, List[TradePlan]] = {}
        for trade in trades:
            by_symbol.setdefault(trade.symbol, []).append(trade)

        cap = max(1, get_settings().trade_monitor_max_symbols)
        never = datetime.min
        ordered = sorted(by_symbol, key=lambda s: (_last_checked.get(s, never), s))
        chosen, deferred = ordered[:cap], ordered[cap:]
        stats["deferred"] = len(deferred)
        if deferred:
            _log.info("trade monitor: %d symbols over the cap of %d wait for the next run", len(deferred), cap)

        for symbol in chosen:
            stats["symbols"] += 1
            symbol_trades = by_symbol[symbol]
            start = max(min(anchor_et(t) for t in symbol_trades), now_et - LOOKBACK)
            try:
                frame = await bar_service.get_bars(db, symbol, RESOLUTION, start, now_et)
                db.commit()  # the bar cache rows the read wrote
            except Exception:
                db.rollback()
                stats["errors"] += 1
                _log.exception("trade monitor: bars failed for %s", symbol)
                continue
            _last_checked[symbol] = now.replace(tzinfo=None)
            if frame is None or frame.empty:
                stats["no_bars"] += 1
                _log.info("trade monitor: no bars for %s; skipped", symbol)
                continue
            bars = [(ts.to_pydatetime(), float(row["high"]), float(row["low"])) for ts, row in frame.iterrows()]
            for trade in symbol_trades:
                stats["trades"] += 1
                trade_id = trade.id
                try:
                    for key in keys_for(trade):
                        if key in (trade.fired or {}):
                            continue
                        crossing = first_crossing(trade, key, bars)
                        if crossing is None:
                            continue
                        if _claim(db, trade_id, key, crossing, now):
                            stats["fired"] += 1
                            if _notify(db, trade_id, crossing):
                                stats["emails"] += 1
                except Exception:
                    db.rollback()
                    stats["errors"] += 1
                    _log.exception("trade monitor: failed on trade=%s", trade_id)
        return stats
    finally:
        if owned:
            db.close()


def _claim(db: Session, trade_id: str, key: str, crossing: Crossing, now: datetime) -> bool:
    """Record the reminder as sent, under a row lock, before sending it.

    Two runs at once (two processes during a deploy) cannot both claim the
    same key: the second waits on the lock and then finds it taken. A crash
    after this commit loses one reminder rather than sending two. SQLite
    ignores FOR UPDATE; tests run single-threaded.
    """
    row = db.execute(
        select(TradePlan).where(TradePlan.id == trade_id).with_for_update()
        .execution_options(populate_existing=True)
    ).scalar_one_or_none()
    if row is None or row.state not in ("watching", "in_trade") or key in (row.fired or {}) or key not in keys_for(row):
        db.rollback()
        return False
    fired = dict(row.fired or {})
    fired[key] = {
        "at": et_to_utc(crossing.bar_time_et).isoformat(),
        "sent": now.astimezone(timezone.utc).isoformat(),
    }
    row.fired = fired
    db.commit()
    return True


def _notify(db: Session, trade_id: str, crossing: Crossing) -> bool:
    """The in-app notice, then the email. Best-effort: a failure is logged
    and never undoes the claim. Returns whether an email was sent."""
    from app.emails.trade_reminder import TradeReminder, body, render
    from app.models.notification_banner import NotificationBannerEntry
    from app.services.notice_inbox import ACT, TRADE
    from app.services.email_service import send_email

    trade = db.get(TradePlan, trade_id)
    user = db.get(User, trade.user_id) if trade else None
    if trade is None or user is None:
        return False
    option_label = None
    if trade.option:
        opt = trade.option
        try:
            expiry = datetime.strptime(str(opt.get("expiration")), "%Y-%m-%d").strftime("%b %-d")
        except ValueError:
            expiry = str(opt.get("expiration"))
        option_label = f"${float(opt.get('strike', 0)):g} {opt.get('kind', '')}, {expiry}"
    reminder = TradeReminder(
        symbol=trade.symbol, key=crossing.key, level=crossing.level, reached_at_et=crossing.bar_time_et,
        entry=trade.entry, give_up=trade.give_up, target=trade.target, quantity=trade.quantity,
        instrument=trade.instrument, option_label=option_label, entered=trade.state == "in_trade",
    )
    rendered = render(user, reminder)
    try:
        db.add(NotificationBannerEntry(
            user_id=user.id, title=rendered["subject"][:280], body=body(reminder)[:500],
            strategy_slug=trade.id, source_kind=TRADE, level=ACT, symbol=trade.symbol,
        ))
        db.commit()
    except Exception:
        db.rollback()
        _log.exception("trade monitor: notice write failed trade=%s", trade.id)
    try:
        return bool(send_email(
            db, user, template="trade_reminder", subject=rendered["subject"],
            html=rendered["html"], text=rendered["text"], category="transactional",
        ))
    except Exception:
        _log.exception("trade monitor: email failed trade=%s", trade.id)
        return False
