"""Revamp B2 — the trade monitor.

What these pin (the reviewer's definition of done first):
  - a trade whose entry is crossed in stored bars produces exactly one
    notice and one email, and a second run produces none;
  - with the switch off, nothing is fetched or written (no bar-service call);
  - only bars that began after the save or the entry count, including the
    bar that straddles that moment;
  - the entry rule depends on where the entry sits against the price at save;
  - give-up and target follow the side (shares/call rise, put falls);
  - moving a price lets its reminder fire again;
  - an email failure keeps the reminder recorded (never sent twice);
  - New York time on both sides of a daylight-saving change;
  - the symbol cap, least recently checked first;
  - trade reminders stay off the inbox, a source's history and the web's
    pending banners.
"""
from __future__ import annotations

import asyncio
import uuid
from datetime import datetime, timedelta, timezone
from types import SimpleNamespace
from typing import List, Optional, Tuple

import pandas as pd
import pytest
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.api.routes import trade_plans as routes
from app.jobs import trade_monitor_job as job
from app.models.notification_banner import NotificationBannerEntry
from app.models.trade_plan import TradePlan
from app.schemas.trade_plans import TradePlanUpdate
from app.services import notice_inbox as ni

# Monday 2026-12-07, New York on standard time (UTC-5).
SAVED_UTC = datetime(2026, 12, 7, 15, 2)          # 10:02 ET
NOW_UTC = datetime(2026, 12, 7, 16, 0, tzinfo=timezone.utc)  # 11:00 ET

PUT_OPTION = {"kind": "put", "strike": 125.0, "premium": 12.40, "expiration": "2027-01-15",
              "contract_id": "NVDA270115P00125000", "is_estimate": True}


def et(h: int, m: int, day: int = 7) -> datetime:
    return datetime(2026, 12, day, h, m)


class FakeBars:
    """Stands in for IntradayBarService: bars per symbol, calls recorded."""

    def __init__(self, bars: Optional[dict] = None) -> None:
        self.bars = bars or {}
        self.calls: List[Tuple[str, datetime, datetime]] = []

    async def get_bars(self, db, symbol, resolution, start, end):
        assert resolution == "5min"
        self.calls.append((symbol, start, end))
        rows = self.bars.get(symbol, [])
        if not rows:
            return pd.DataFrame()
        frame = pd.DataFrame(
            [{"bar_time": t, "open": (h + l) / 2, "high": h, "low": l, "close": (h + l) / 2, "volume": 1000}
             for t, h, l in rows]
        ).set_index("bar_time")
        return frame


@pytest.fixture
def switch(monkeypatch):
    state = SimpleNamespace(trade_monitor_enabled=True, trade_monitor_max_symbols=60)
    monkeypatch.setattr(job, "get_settings", lambda: state)
    job._last_checked.clear()
    job.signals.clear_caches()
    yield state
    job._last_checked.clear()
    job.signals.clear_caches()


@pytest.fixture
def emails(monkeypatch):
    sent: List[dict] = []
    state = SimpleNamespace(fail=False)

    def fake_send(db, user, *, template, subject, html, text, category="marketing"):
        if state.fail:
            raise RuntimeError("Resend is down")
        sent.append({"to": user.id, "template": template, "subject": subject, "text": text, "category": category})
        return True

    monkeypatch.setattr("app.services.email_service.send_email", fake_send)
    state.sent = sent
    return state


def make_trade(db: Session, user, **kw) -> TradePlan:
    cols = dict(
        id=str(uuid.uuid4()), user_id=user.id, symbol="NVDA", instrument="shares",
        entry=140.00, give_up=124.30, target=171.22, risk_percent=1.0, quantity=27,
        horizon="short", option=None, price_at_save=138.81, state="watching",
        fired={}, created_at=SAVED_UTC, updated_at=SAVED_UTC,
    )
    cols.update(kw)
    row = TradePlan(**cols)
    db.add(row)
    db.commit()
    return row


class NoTopUp:
    """Stands in for PriceDataService: the daily top-up, recorded."""

    def __init__(self) -> None:
        self.calls: List[str] = []

    async def ensure_last_close(self, db, symbol):
        self.calls.append(symbol)


def run(db, bars, now=NOW_UTC, prices=None) -> dict:
    return asyncio.run(job.run_trade_monitor(db=db, bar_service=bars, prices=prices or NoTopUp(), now_utc=now))


def notices(db: Session) -> List[NotificationBannerEntry]:
    return db.execute(select(NotificationBannerEntry).order_by(NotificationBannerEntry.id)).scalars().all()


# ── the definition of done ───────────────────────────────────────────────────


def test_a_crossed_entry_sends_one_notice_and_one_email_and_a_second_run_sends_none(
    db: Session, make_user, switch, emails,
) -> None:
    user = make_user(email="monitor-a@test.com")
    trade = make_trade(db, user)  # entry 140 above the 138.81 at save: needs a high ≥ 140
    bars = FakeBars({"NVDA": [(et(10, 10), 139.50, 138.90), (et(10, 35), 140.20, 139.40), (et(10, 40), 141.0, 140.1)]})

    stats = run(db, bars)
    assert (stats["fired"], stats["emails"]) == (1, 1)
    [notice] = notices(db)
    assert notice.title == "NVDA reached your entry, $140.00, around 10:35 ET on Dec 7"
    assert (notice.source_kind, notice.level, notice.strategy_slug, notice.symbol) == ("trade", "act", trade.id, "NVDA")
    assert "Livermore has placed nothing." in notice.body
    [email] = emails.sent
    assert email["subject"] == notice.title and email["template"] == "trade_reminder"
    assert email["category"] == "transactional" and email["to"] == user.id

    db.refresh(trade)
    assert trade.fired["entry"]["at"] == "2026-12-07T15:35:00+00:00"  # the bar's time, in UTC
    assert trade.fired["entry"]["sent"] == "2026-12-07T16:00:00+00:00"
    assert trade.state == "watching"  # the monitor never changes a trade

    again = run(db, bars, now=NOW_UTC + timedelta(minutes=5))
    assert again["fired"] == 0 and len(notices(db)) == 1 and len(emails.sent) == 1


def test_switched_off_nothing_is_fetched_or_written(db: Session, make_user, switch, emails) -> None:
    switch.trade_monitor_enabled = False
    user = make_user(email="monitor-off@test.com")
    trade = make_trade(db, user)
    bars = FakeBars({"NVDA": [(et(10, 35), 150.0, 139.0)]})

    assert run(db, bars)["enabled"] is False
    assert job.monitor_trades() == {"enabled": False}
    assert bars.calls == [] and notices(db) == [] and emails.sent == []
    db.refresh(trade)
    assert trade.fired == {}


def test_outside_the_session_nothing_is_fetched(db: Session, make_user, switch, emails) -> None:
    make_trade(db, make_user(email="monitor-hours@test.com"))
    bars = FakeBars({"NVDA": [(et(10, 35), 150.0, 139.0)]})
    for now in (datetime(2026, 12, 7, 14, 25, tzinfo=timezone.utc),   # 9:25 ET
                datetime(2026, 12, 7, 21, 35, tzinfo=timezone.utc),   # 16:35 ET
                datetime(2026, 12, 5, 16, 0, tzinfo=timezone.utc)):   # Saturday
        assert run(db, bars, now=now)["in_window"] is False
    assert bars.calls == []


# ── which bars count ─────────────────────────────────────────────────────────


def test_the_bar_straddling_the_save_does_not_count(db: Session, make_user, switch, emails) -> None:
    """Saved at 10:02 ET. The 10:00 bar began before the save; the 10:05
    label is ambiguous (FMP labels the start, Alpha Vantage the end, which
    would be 10:00–10:05). Neither counts; 10:10 is the first that does."""
    user = make_user(email="monitor-straddle@test.com")
    trade = make_trade(db, user)
    bars = FakeBars({"NVDA": [(et(10, 0), 141.0, 138.0), (et(10, 5), 141.0, 138.0)]})
    assert run(db, bars)["fired"] == 0

    bars.bars["NVDA"].append((et(10, 10), 140.5, 139.0))
    assert run(db, bars, now=NOW_UTC + timedelta(minutes=5))["fired"] == 1
    db.refresh(trade)
    assert trade.fired["entry"]["at"] == "2026-12-07T15:10:00+00:00"


def test_an_entered_trade_counts_bars_from_its_entry_not_its_save(db: Session, make_user, switch, emails) -> None:
    user = make_user(email="monitor-entered@test.com")
    trade = make_trade(db, user, state="in_trade", entered_price=140.0,
                       entered_at=datetime(2026, 12, 7, 15, 30))  # 10:30 ET
    # A give-up touch at 10:20, before the entry: not counted.
    bars = FakeBars({"NVDA": [(et(10, 20), 139.0, 124.0), (et(10, 40), 141.0, 139.0)]})
    assert run(db, bars)["fired"] == 0
    db.refresh(trade)
    assert trade.fired == {}


# ── the entry rule ───────────────────────────────────────────────────────────


@pytest.mark.parametrize(
    "entry, bar, fires",
    [
        # Entry above the price at save: a high at or past it.
        (140.00, (140.00, 139.00), True),
        (140.00, (139.99, 137.00), False),
        # Entry below the price at save: a low at or past it.
        (136.00, (139.00, 136.00), True),
        (136.00, (141.00, 136.01), False),
        # Entry at the price at save: the bar's range contains it.
        (138.81, (139.00, 138.50), True),
        (138.81, (140.00, 138.90), False),
    ],
)
def test_the_entry_rule_follows_where_the_entry_sits(
    db: Session, make_user, switch, emails, entry, bar, fires,
) -> None:
    user = make_user(email=f"monitor-entry-{uuid.uuid4().hex[:6]}@test.com")
    make_trade(db, user, entry=entry)
    bars = FakeBars({"NVDA": [(et(10, 30), bar[0], bar[1])]})
    assert run(db, bars)["fired"] == (1 if fires else 0)


# ── give-up and target, by side ──────────────────────────────────────────────


def _entered(db, user, **kw) -> TradePlan:
    return make_trade(db, user, state="in_trade", entered_price=kw.pop("entered_price", 140.0),
                      entered_at=datetime(2026, 12, 7, 15, 2), **kw)


def test_shares_give_up_on_a_low_and_reach_the_target_on_a_high(db: Session, make_user, switch, emails) -> None:
    user = make_user(email="monitor-rise@test.com")
    trade = _entered(db, user, entry=140.0, give_up=124.30, target=171.22)
    bars = FakeBars({"NVDA": [(et(10, 30), 171.22, 160.0), (et(10, 45), 150.0, 124.30)]})
    assert run(db, bars)["fired"] == 2
    db.refresh(trade)
    assert set(trade.fired) == {"give_up", "target"}
    titles = sorted(n.title for n in notices(db))
    assert titles == ["NVDA reached your give-up price, $124.30, around 10:45 ET on Dec 7",
                      "NVDA reached your target, $171.22, around 10:30 ET on Dec 7"]


def test_a_put_gives_up_on_a_high_and_reaches_the_target_on_a_low(db: Session, make_user, switch, emails) -> None:
    user = make_user(email="monitor-put@test.com")
    trade = _entered(db, user, instrument="put", option=PUT_OPTION, quantity=2,
                     entry=138.81, give_up=150.0, target=120.0)
    # A low of 124 does not reach a put's give-up (that is above); a high of
    # 150 does. A high of 171 never reaches its target (below).
    bars = FakeBars({"NVDA": [(et(10, 30), 171.0, 124.0)]})
    assert run(db, bars)["fired"] == 1
    db.refresh(trade)
    assert set(trade.fired) == {"give_up"}

    bars.bars["NVDA"].append((et(10, 50), 125.0, 119.5))
    assert run(db, bars, now=NOW_UTC + timedelta(minutes=5))["fired"] == 1
    db.refresh(trade)
    assert set(trade.fired) == {"give_up", "target"}
    target_notice = [n for n in notices(db) if "target" in n.title][0]
    assert "2 contracts of the $125 put, Jan 15" in target_notice.body


# ── moving a price, failures ─────────────────────────────────────────────────


def test_moving_the_entry_lets_its_reminder_fire_again(db: Session, make_user, switch, emails) -> None:
    user = make_user(email="monitor-move@test.com")
    trade = make_trade(db, user)
    bars = FakeBars({"NVDA": [(et(10, 30), 140.5, 139.0)]})
    assert run(db, bars)["fired"] == 1

    routes.update_trade(trade.id, TradePlanUpdate(entry=141.0), user=user, db=db)
    db.refresh(trade)
    assert trade.fired == {}
    bars.bars["NVDA"].append((et(10, 55), 141.2, 140.0))
    assert run(db, bars, now=NOW_UTC + timedelta(minutes=5))["fired"] == 1
    assert len(notices(db)) == 2 and len(emails.sent) == 2


def test_an_email_failure_keeps_the_reminder_recorded(db: Session, make_user, switch, emails) -> None:
    emails.fail = True
    user = make_user(email="monitor-fail@test.com")
    trade = make_trade(db, user)
    bars = FakeBars({"NVDA": [(et(10, 30), 140.5, 139.0)]})

    stats = run(db, bars)
    assert (stats["fired"], stats["emails"]) == (1, 0)
    db.refresh(trade)
    assert "entry" in trade.fired
    assert len(notices(db)) == 1  # the in-app notice still went out
    emails.fail = False
    assert run(db, bars, now=NOW_UTC + timedelta(minutes=5))["fired"] == 0
    assert emails.sent == []


def test_a_bar_failure_for_one_symbol_does_not_stop_the_others(db: Session, make_user, switch, emails) -> None:
    user = make_user(email="monitor-err@test.com")
    make_trade(db, user, symbol="AMD")
    make_trade(db, user, symbol="NVDA")

    class Flaky(FakeBars):
        async def get_bars(self, db, symbol, resolution, start, end):
            if symbol == "AMD":
                raise RuntimeError("provider down")
            return await super().get_bars(db, symbol, resolution, start, end)

    stats = run(db, Flaky({"NVDA": [(et(10, 30), 140.5, 139.0)]}))
    assert (stats["errors"], stats["fired"]) == (1, 1)


def test_a_symbol_without_bars_is_skipped(db: Session, make_user, switch, emails) -> None:
    make_trade(db, make_user(email="monitor-nobars@test.com"))
    stats = run(db, FakeBars({}))
    assert (stats["no_bars"], stats["fired"]) == (1, 0)


def test_closed_trades_are_not_watched(db: Session, make_user, switch, emails) -> None:
    make_trade(db, make_user(email="monitor-closed@test.com"), state="closed", closed_at=SAVED_UTC)
    bars = FakeBars({"NVDA": [(et(10, 30), 200.0, 100.0)]})
    assert run(db, bars)["symbols"] == 0 and bars.calls == []


# ── time ─────────────────────────────────────────────────────────────────────


def test_new_york_time_on_both_sides_of_the_march_clock_change() -> None:
    # Friday 2026-03-06, standard time (UTC-5); Monday 2026-03-09, daylight (UTC-4).
    assert job.utc_to_et(datetime(2026, 3, 6, 15, 0)) == datetime(2026, 3, 6, 10, 0)
    assert job.utc_to_et(datetime(2026, 3, 9, 14, 0)) == datetime(2026, 3, 9, 10, 0)
    assert job.et_to_utc(datetime(2026, 3, 6, 10, 0)).isoformat() == "2026-03-06T15:00:00+00:00"
    assert job.et_to_utc(datetime(2026, 3, 9, 10, 0)).isoformat() == "2026-03-09T14:00:00+00:00"
    # 13:35 UTC is 8:35 before the change (closed) and 9:35 after (open).
    assert not job.in_run_window(job.utc_to_et(datetime(2026, 3, 6, 13, 35)))
    assert job.in_run_window(job.utc_to_et(datetime(2026, 3, 9, 13, 35)))


def test_after_the_clock_change_a_crossing_is_reported_in_new_york_time(
    db: Session, make_user, switch, emails,
) -> None:
    user = make_user(email="monitor-dst@test.com")
    trade = make_trade(db, user, created_at=datetime(2026, 3, 9, 13, 40))  # 9:40 EDT
    bars = FakeBars({"NVDA": [(datetime(2026, 3, 9, 9, 50), 140.5, 139.0)]})
    run(db, bars, now=datetime(2026, 3, 9, 14, 30, tzinfo=timezone.utc))
    db.refresh(trade)
    assert trade.fired["entry"]["at"] == "2026-03-09T13:50:00+00:00"
    assert notices(db)[0].title.endswith("around 9:50 ET on Mar 9")


# ── the cap ──────────────────────────────────────────────────────────────────


def test_the_symbol_cap_defers_the_rest_least_recently_checked_first(
    db: Session, make_user, switch, emails,
) -> None:
    switch.trade_monitor_max_symbols = 2
    user = make_user(email="monitor-cap@test.com")
    for symbol in ("AAA", "BBB", "CCC"):
        make_trade(db, user, symbol=symbol)
    bars = FakeBars({})

    first = run(db, bars)
    assert (first["symbols"], first["deferred"]) == (2, 1)
    assert [c[0] for c in bars.calls] == ["AAA", "BBB"]

    bars.calls.clear()
    run(db, bars, now=NOW_UTC + timedelta(minutes=5))
    assert [c[0] for c in bars.calls][0] == "CCC"


def test_one_fetch_per_symbol_however_many_trades(db: Session, make_user, switch, emails) -> None:
    a, b = make_user(email="monitor-one-a@test.com"), make_user(email="monitor-one-b@test.com")
    make_trade(db, a)
    make_trade(db, b, entry=136.0)
    bars = FakeBars({"NVDA": [(et(10, 30), 140.5, 135.5)]})
    assert run(db, bars)["fired"] == 2
    assert len(bars.calls) == 1


# ── trade reminders stay off the existing surfaces ───────────────────────────


def test_trade_reminders_stay_off_the_inbox_history_and_web_banners(
    db: Session, make_user, switch, emails,
) -> None:
    from app.api.routes.notifications import list_pending_banners

    user = make_user(email="monitor-surfaces@test.com")
    trade = make_trade(db, user)
    run(db, FakeBars({"NVDA": [(et(10, 30), 140.5, 139.0)]}))
    assert len(notices(db)) == 1

    groups, muted = ni.inbox(db, user.id)
    assert groups == [] and muted == []
    assert list_pending_banners(current_user=user, db=db) == []
    with pytest.raises(ni.UnknownSource):
        ni.history(db, user.id, trade.id)
    # Rows from before `source_kind` existed are still shown.
    db.add(NotificationBannerEntry(user_id=user.id, title="⚡ Trend — LONG NVDA", body="x"))
    db.commit()
    assert len(list_pending_banners(current_user=user, db=db)) == 1


def test_a_trade_reminder_can_be_marked_read_by_its_trade(db: Session, make_user, switch, emails) -> None:
    user = make_user(email="monitor-read@test.com")
    trade = make_trade(db, user)
    run(db, FakeBars({"NVDA": [(et(10, 30), 140.5, 139.0)]}))
    assert ni.mark_read(db, user.id, source_id=trade.id) == 1
