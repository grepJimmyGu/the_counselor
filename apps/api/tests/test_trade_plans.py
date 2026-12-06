"""Revamp B1 — stored trades (/api/trades).

What these pin: the price-order rule matches the app's; an option contract
goes with a call or put and only then; a trade moves watching → in_trade →
closed and nowhere else; the user closes it, with how it ended; moving a
price lets its reminder fire again; one user never sees or changes
another's trade; the open-trade cap; and the table is additive (no foreign
key to users.id, String(36) user ids).
"""
from __future__ import annotations

from typing import Any, Dict

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine, inspect as sa_inspect
from sqlalchemy.orm import Session, sessionmaker
from sqlalchemy.pool import StaticPool

from app.api.deps import get_current_user
from app.api.routes import trade_plans as routes
from app.db.migrations import run_startup_migrations
from app.db.session import Base, get_db
from app.main import app
from app.models.trade_plan import TradePlan

CALL = {"kind": "call", "strike": 125.0, "premium": 14.23, "expiration": "2027-01-15",
        "contract_id": "NVDA270115C00125000", "is_estimate": True}
PUT = {"kind": "put", "strike": 125.0, "premium": 12.40, "expiration": "2027-01-15",
       "contract_id": "NVDA270115P00125000", "is_estimate": True}


def shares(**overrides: Any) -> Dict[str, Any]:
    body = {"symbol": "nvda", "instrument": "shares", "entry": 138.81, "give_up": 124.30,
            "target": 171.22, "risk_percent": 1.0, "quantity": 27, "horizon": "short",
            "price_at_save": 138.81}
    body.update(overrides)
    return body


@pytest.fixture
def db() -> Session:
    """One shared connection: the routes run on another thread, and an
    in-memory SQLite database is per connection."""
    engine = create_engine("sqlite://", connect_args={"check_same_thread": False}, poolclass=StaticPool, future=True)
    Base.metadata.create_all(bind=engine)
    run_startup_migrations(engine)
    session = sessionmaker(bind=engine, autoflush=False, autocommit=False, future=True)()
    try:
        yield session
    finally:
        session.close()
        engine.dispose()


@pytest.fixture
def api(db: Session, make_user):
    users = {"a": make_user(email="trades-a@test.com"), "b": make_user(email="trades-b@test.com")}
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


def _create(api, **overrides: Any) -> Dict[str, Any]:
    r = api.client.post("/api/trades", json=shares(**overrides))
    assert r.status_code == 201, r.text
    return r.json()


# ── creating ────────────────────────────────────────────────────────────────


def test_a_watched_share_trade_is_saved_as_sent(api) -> None:
    t = _create(api)
    assert t["symbol"] == "NVDA" and t["instrument"] == "shares" and t["state"] == "watching"
    assert (t["entry"], t["give_up"], t["target"], t["quantity"], t["horizon"]) == (138.81, 124.30, 171.22, 27, "short")
    assert t["entered_price"] is None and t["entered_at"] is None and t["fired"] == {}
    assert t["option"] is None


def test_a_call_and_a_put_carry_their_contract(api) -> None:
    call = _create(api, instrument="call", option=CALL, quantity=None, risk_percent=None)
    assert call["option"]["strike"] == 125.0 and call["quantity"] is None and call["risk_percent"] is None
    put = _create(api, instrument="put", entry=138.81, give_up=171.22, target=73.99, option=PUT)
    assert put["instrument"] == "put" and put["option"]["kind"] == "put"


@pytest.mark.parametrize("overrides, says", [
    ({"give_up": 140.0}, "For a rise"),                         # give-up above entry
    ({"target": 130.0}, "For a rise"),                          # target below entry
    ({"instrument": "put", "option": PUT}, "For a put"),         # rise-shaped prices on a put
    ({"instrument": "call"}, "needs its option contract"),
    ({"option": CALL}, "has no option contract"),
    ({"instrument": "put", "give_up": 171.22, "target": 73.99, "option": CALL}, "must match"),
    ({"state": "in_trade"}, "needs the price it was entered at"),
    ({"entered_price": 138.0}, "has no entry yet"),
    ({"symbol": "not a ticker!"}, "Not a ticker"),
    ({"risk_percent": 6}, ""),
    ({"entry": 0}, ""),
])
def test_what_cannot_be_saved_is_refused_with_a_reason(api, overrides, says) -> None:
    r = api.client.post("/api/trades", json=shares(**overrides))
    assert r.status_code == 422
    assert says in r.text


def test_a_trade_saved_as_placed_is_in_trade_with_its_entry(api) -> None:
    t = _create(api, state="in_trade", entered_price=139.10, quantity=25)
    assert t["state"] == "in_trade" and t["entered_price"] == 139.10 and t["entered_at"] and t["quantity"] == 25


# ── reading ─────────────────────────────────────────────────────────────────


def test_the_list_is_newest_first_and_filters_by_state(api) -> None:
    first = _create(api, symbol="AAPL")
    second = _create(api, symbol="MSFT", state="in_trade", entered_price=138.81)
    listed = api.client.get("/api/trades").json()
    assert [t["id"] for t in listed] == [second["id"], first["id"]]
    watching = api.client.get("/api/trades", params={"state": "watching"}).json()
    assert [t["id"] for t in watching] == [first["id"]]
    assert api.client.get(f"/api/trades/{first['id']}").json()["symbol"] == "AAPL"


def test_another_users_trade_is_not_found_whatever_is_asked(api) -> None:
    mine = _create(api)
    api.as_user("b")
    tid = mine["id"]
    assert api.client.get("/api/trades").json() == []
    assert api.client.get(f"/api/trades/{tid}").status_code == 404
    assert api.client.patch(f"/api/trades/{tid}", json={"target": 180}).status_code == 404
    assert api.client.post(f"/api/trades/{tid}/entered", json={"price": 139}).status_code == 404
    assert api.client.post(f"/api/trades/{tid}/close", json={"reason": "other"}).status_code == 404
    assert api.client.delete(f"/api/trades/{tid}").status_code == 404
    api.as_user("a")
    assert api.client.get(f"/api/trades/{tid}").json()["state"] == "watching"


# ── moving through its life ─────────────────────────────────────────────────


def test_watching_then_entered_then_closed_by_the_user(api) -> None:
    tid = _create(api)["id"]
    entered = api.client.post(f"/api/trades/{tid}/entered", json={"price": 139.05, "quantity": 26}).json()
    assert entered["state"] == "in_trade" and entered["entered_price"] == 139.05 and entered["quantity"] == 26
    # Entered without a quantity keeps the one saved.
    tid2 = _create(api)["id"]
    assert api.client.post(f"/api/trades/{tid2}/entered", json={"price": 139}).json()["quantity"] == 27

    closed = api.client.post(f"/api/trades/{tid}/close", json={"reason": "target", "price": 171.5}).json()
    assert closed["state"] == "closed" and closed["closed_reason"] == "target" and closed["closed_price"] == 171.5
    assert closed["closed_at"]


def test_a_watched_trade_can_be_closed_without_a_price(api) -> None:
    tid = _create(api)["id"]
    closed = api.client.post(f"/api/trades/{tid}/close", json={"reason": "other"}).json()
    assert closed["state"] == "closed" and closed["closed_price"] is None


def test_closed_is_final_and_entered_happens_once(api) -> None:
    tid = _create(api)["id"]
    assert api.client.post(f"/api/trades/{tid}/entered", json={"price": 139}).status_code == 200
    second = api.client.post(f"/api/trades/{tid}/entered", json={"price": 140})
    assert second.status_code == 409 and "Only a watched trade" in second.text
    api.client.post(f"/api/trades/{tid}/close", json={"reason": "give_up", "price": 124})
    assert api.client.post(f"/api/trades/{tid}/close", json={"reason": "other"}).status_code == 409
    assert api.client.patch(f"/api/trades/{tid}", json={"target": 180}).status_code == 409
    assert api.client.post(f"/api/trades/{tid}/entered", json={"price": 139}).status_code == 409


def test_by_user_is_not_a_reason(api) -> None:
    tid = _create(api)["id"]
    assert api.client.post(f"/api/trades/{tid}/close", json={"reason": "by_user"}).status_code == 422


# ── moving a price ──────────────────────────────────────────────────────────


def test_moving_a_price_clears_its_reminder_and_keeps_the_others(api, db: Session) -> None:
    tid = _create(api)["id"]
    row = db.get(TradePlan, tid)
    # B2 changed what `fired` holds: each reminder's bar time and send time,
    # not one timestamp string (the reviewer asked for the bar time in every
    # reminder). The shape below is what the monitor writes.
    row.fired = {key: {"at": f"2026-12-07T{h}:00:00+00:00", "sent": f"2026-12-07T{h}:20:00+00:00"}
                 for key, h in (("entry", 15), ("give_up", 16), ("target", 17))}
    db.commit()

    moved = api.client.patch(f"/api/trades/{tid}", json={"give_up": 126.0}).json()
    assert moved["give_up"] == 126.0
    assert set(moved["fired"]) == {"entry", "target"}
    assert moved["fired"]["entry"] == {"at": "2026-12-07T15:00:00Z", "sent": "2026-12-07T15:20:00Z"}
    # The same price again is no move: nothing else is cleared.
    again = api.client.patch(f"/api/trades/{tid}", json={"target": 171.22}).json()
    assert set(again["fired"]) == {"entry", "target"}


def test_the_entry_moves_only_while_watching_and_the_order_is_checked(api) -> None:
    tid = _create(api)["id"]
    assert api.client.patch(f"/api/trades/{tid}", json={"entry": 136.0}).json()["entry"] == 136.0
    bad = api.client.patch(f"/api/trades/{tid}", json={"give_up": 137.0})
    assert bad.status_code == 422 and "For a rise" in bad.text
    assert api.client.patch(f"/api/trades/{tid}", json={}).status_code == 422

    api.client.post(f"/api/trades/{tid}/entered", json={"price": 136.1})
    locked = api.client.patch(f"/api/trades/{tid}", json={"entry": 135.0})
    assert locked.status_code == 409 and "once the trade is entered" in locked.text
    # Give-up and target still move on an open trade.
    assert api.client.patch(f"/api/trades/{tid}", json={"give_up": 130.0, "target": 180.0}).status_code == 200


def test_fired_survives_an_in_place_change_and_a_reread(db: Session, make_user) -> None:
    """A plain JSON column misses in-place changes; MutableDict must not."""
    user = make_user(email="trades-fired@test.com")
    row = TradePlan(id="t-fired", user_id=user.id, symbol="NVDA", instrument="shares", entry=10, give_up=9,
                    target=12, horizon="long", price_at_save=10, state="watching", fired={})
    db.add(row)
    db.commit()
    row.fired["entry"] = "2026-12-07T15:00:00"
    db.commit()
    db.expire_all()
    assert db.get(TradePlan, "t-fired").fired == {"entry": "2026-12-07T15:00:00"}


# ── limits and removal ──────────────────────────────────────────────────────


def test_fifty_open_trades_is_the_most_and_closed_ones_do_not_count(api, monkeypatch) -> None:
    monkeypatch.setattr(routes, "MAX_OPEN_TRADES_PER_USER", 3)
    ids = [_create(api)["id"] for _ in range(3)]
    full = api.client.post("/api/trades", json=shares())
    assert full.status_code == 409 and "the most there can be" in full.text
    api.client.post(f"/api/trades/{ids[0]}/close", json={"reason": "other"})
    assert api.client.post("/api/trades", json=shares()).status_code == 201
    assert routes.MAX_OPEN_TRADES_PER_USER == 3  # the patched value; the real one is 50


def test_the_real_cap_is_fifty() -> None:
    assert routes.MAX_OPEN_TRADES_PER_USER == 50


def test_delete_is_a_204_with_no_body_and_the_trade_is_gone(api) -> None:
    tid = _create(api)["id"]
    r = api.client.delete(f"/api/trades/{tid}")
    assert r.status_code == 204 and r.content == b""
    assert api.client.get(f"/api/trades/{tid}").status_code == 404


def test_signed_out_is_refused() -> None:
    assert TestClient(app).get("/api/trades").status_code == 401


# ── the table ───────────────────────────────────────────────────────────────


def test_the_table_is_additive_no_foreign_key_to_users(db: Session) -> None:
    inspector = sa_inspect(db.get_bind())
    assert "trade_plans" in inspector.get_table_names()
    assert inspector.get_foreign_keys("trade_plans") == []
    user_id = next(c for c in inspector.get_columns("trade_plans") if c["name"] == "user_id")
    assert getattr(user_id["type"], "length", None) == 36
    indexed = {tuple(i["column_names"]) for i in inspector.get_indexes("trade_plans")}
    assert ("user_id",) in indexed and ("state",) in indexed


# ── reminders on the trade (B2) ─────────────────────────────────────────────


def test_each_trade_carries_its_reminders_from_one_query_per_list(api, db: Session) -> None:
    from sqlalchemy import event

    from app.models.notification_banner import NotificationBannerEntry

    ids = [_create(api)["id"] for _ in range(3)]
    user_id = db.get(TradePlan, ids[0]).user_id
    for n, tid in enumerate(ids[:2]):
        db.add(NotificationBannerEntry(user_id=user_id, title=f"NVDA reached your entry ({n})", body="b",
                                       strategy_slug=tid, source_kind="trade", level="act", symbol="NVDA"))
    # Not a trade reminder, though it names a trade id: never attached.
    db.add(NotificationBannerEntry(user_id=user_id, title="other", body="b", strategy_slug=ids[2]))
    db.commit()

    statements = []
    engine = db.get_bind()
    listener = lambda conn, cursor, stmt, *a: statements.append(stmt)  # noqa: E731
    event.listen(engine, "before_cursor_execute", listener)
    try:
        listed = {t["id"]: t for t in api.client.get("/api/trades").json()}
    finally:
        event.remove(engine, "before_cursor_execute", listener)
    assert sum("notification_banner_entries" in s for s in statements) == 1
    assert [r["title"] for r in listed[ids[0]]["reminders"]] == ["NVDA reached your entry (0)"]
    assert listed[ids[0]]["reminders"][0]["read"] is False
    assert listed[ids[2]]["reminders"] == []

    one = api.client.get(f"/api/trades/{ids[1]}").json()
    assert [r["title"] for r in one["reminders"]] == ["NVDA reached your entry (1)"]
    # Another user's trade reminders never show.
    api.as_user("b")
    assert api.client.get("/api/trades").json() == []


# ── whether reminders are being sent (B4a) ──────────────────────────────────


@pytest.mark.parametrize("on", [False, True])
def test_the_reminder_status_says_what_the_monitor_is_doing(api, monkeypatch, on) -> None:
    from types import SimpleNamespace

    import app.core.config as config

    monkeypatch.setattr(config, "get_settings", lambda: SimpleNamespace(trade_monitor_enabled=on))
    r = api.client.get("/api/trades/reminders")
    assert r.status_code == 200, r.text  # not read as a trade id
    assert r.json() == {
        "sending": on, "hours": "9:30 am–4:00 pm ET, weekdays", "opens": "09:30", "closes": "16:00",
        "time_zone": "America/New_York", "delay_minutes": 15, "channels": ["in the app", "by email"],
    }


def test_the_reminder_status_is_built_from_the_monitors_own_hours(api, monkeypatch) -> None:
    from datetime import time

    from app.jobs import trade_monitor_job as monitor

    monkeypatch.setattr(monitor, "SESSION_OPEN", time(10, 0))
    monkeypatch.setattr(monitor, "SESSION_CLOSE", time(15, 45))
    monkeypatch.setattr(monitor, "PRICE_DELAY_MINUTES", 20)
    body = api.client.get("/api/trades/reminders").json()
    assert (body["hours"], body["opens"], body["closes"], body["delay_minutes"]) == (
        "10:00 am–3:45 pm ET, weekdays", "10:00", "15:45", 20)


def test_a_trade_id_still_reaches_its_trade_beside_the_reminder_status(api) -> None:
    tid = _create(api)["id"]
    assert api.client.get(f"/api/trades/{tid}").json()["id"] == tid
    assert api.client.get("/api/trades/not-a-trade").status_code == 404


def test_the_reminder_status_needs_a_signed_in_user() -> None:
    from fastapi.testclient import TestClient as _Client

    assert _Client(app).get("/api/trades/reminders").status_code == 401
