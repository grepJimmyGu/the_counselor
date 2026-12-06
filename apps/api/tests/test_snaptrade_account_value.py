"""Revamp A2 — the value of a user's linked brokerage accounts, for sizing a
trade (GET /api/snaptrade/account-value).

The value comes from the account record `list_user_accounts` already
returns: `balance.total = {amount, currency}`, which the SDK describes as the
account's "Total market value ... (includes cash, equity, fixed income,
etc)". Read-only, one provider call.

The rules these tests pin: a missing value is None, never 0; accounts that a
trade is not sized against are listed but not counted, each with its reason;
there is no total across currencies; not linked is a 200 with a reason; a
provider failure is a 502 with a message.
"""
from __future__ import annotations

from typing import Any, Dict, List
from unittest.mock import MagicMock

import pytest
from cryptography.fernet import Fernet
from fastapi.testclient import TestClient
from sqlalchemy.orm import Session

from app.api.deps import get_current_user
from app.db.session import get_db
from app.main import app
from app.services import snaptrade_service as st


@pytest.fixture
def configured(monkeypatch):
    s = st.get_settings()
    monkeypatch.setattr(s, "snaptrade_client_id", "cid", raising=False)
    monkeypatch.setattr(s, "snaptrade_consumer_key", "ckey", raising=False)
    monkeypatch.setattr(s, "snaptrade_encryption_key", Fernet.generate_key().decode(), raising=False)


def _account(
    account_id: str, amount: Any = 40_000.12, currency: str = "USD",
    synced: str = "2026-12-04T21:05:00Z", **extra: Any,
) -> Dict[str, Any]:
    row: Dict[str, Any] = {
        "id": account_id, "brokerage_authorization": "auth-1", "name": f"Account {account_id}",
        "number": "****1234", "institution_name": "Schwab",
        "sync_status": {"holdings": {"initial_sync_completed": True, "last_successful_sync": synced}},
        "is_paper": False,
    }
    if amount is not None:
        row["balance"] = {"total": {"amount": amount, "currency": currency}}
    else:
        row["balance"] = {"total": None}
    row.update(extra)
    return row


def _api(accounts: List[Dict[str, Any]]) -> MagicMock:
    api = MagicMock()
    api.authentication.register_snap_trade_user.return_value = {"userId": "u1", "userSecret": "SECRET"}
    api.account_information.list_user_accounts.return_value = accounts
    return api


def _registered(make_user, db: Session, api: MagicMock, email: str):
    user = make_user(email=email)
    st.register_user(db, user.id, client=api)
    return user


# ── the service ─────────────────────────────────────────────────────────────


def test_one_account_gives_its_value_currency_and_date(make_user, db: Session, configured) -> None:
    api = _api([_account("a1")])
    user = _registered(make_user, db, api, "av-one@test.com")
    values = st.account_values(db, user.id, client=api)
    assert values.linked and values.reason is None
    assert values.total == 40_000.12 and values.currency == "USD"
    assert values.as_of == "2026-12-04T21:05:00Z"
    (a,) = values.accounts
    assert (a.value, a.currency, a.counted, a.institution_name, a.number) == (40_000.12, "USD", True, "Schwab", "****1234")
    assert values.note is None
    # One provider call for every account, and nothing else.
    assert api.account_information.list_user_accounts.call_count == 1


def test_two_accounts_are_listed_and_summed(make_user, db: Session, configured) -> None:
    api = _api([_account("a1", 40_000.12), _account("a2", 9_999.88, synced="2026-12-03T21:00:00+00:00")])
    user = _registered(make_user, db, api, "av-two@test.com")
    values = st.account_values(db, user.id, client=api)
    assert [a.account_id for a in values.accounts] == ["a1", "a2"]
    assert values.total == 50_000.00
    # The total is as fresh as its stalest part, compared as times.
    assert values.as_of == "2026-12-03T21:00:00+00:00"


def test_two_currencies_have_no_total(make_user, db: Session, configured) -> None:
    api = _api([_account("a1", 40_000, "USD"), _account("a2", 10_000, "CAD")])
    user = _registered(make_user, db, api, "av-fx@test.com")
    values = st.account_values(db, user.id, client=api)
    assert len(values.accounts) == 2
    assert values.total is None and values.currency is None and values.as_of is None
    assert "CAD and USD" in (values.note or "")


def test_a_missing_value_is_none_never_zero(make_user, db: Session, configured) -> None:
    api = _api([_account("a1", 40_000), _account("a2", None)])
    user = _registered(make_user, db, api, "av-missing@test.com")
    values = st.account_values(db, user.id, client=api)
    assert values.accounts[1].value is None
    assert values.total == 40_000
    assert "1 account had no value" in (values.note or "")

    api_none = _api([_account("b1", None), {"id": "b2", "balance": {}}])
    user2 = _registered(make_user, db, api_none, "av-none@test.com")
    nothing = st.account_values(db, user2.id, client=api_none)
    assert nothing.linked and nothing.total is None and nothing.as_of is None
    assert "No account had a value" in (nothing.note or "")


def test_an_amount_sent_as_a_string_is_read(make_user, db: Session, configured) -> None:
    api = _api([_account("a1", "40000.12")])
    user = _registered(make_user, db, api, "av-string@test.com")
    assert st.account_values(db, user.id, client=api).total == 40_000.12


@pytest.mark.parametrize("extra, because", [
    ({"is_paper": True}, "paper"),
    ({"status": "closed"}, "closed"),
    ({"status": "archived"}, "archived"),
    ({"status": "unavailable"}, "unavailable"),
    ({"account_category": "DEPOSIT"}, "bank deposit"),
    ({"account_category": "LOC"}, "line of credit"),
])
def test_accounts_a_trade_is_not_sized_against_are_listed_not_counted(
    make_user, db: Session, configured, extra: Dict[str, Any], because: str
) -> None:
    api = _api([_account("a1", 40_000), _account("a2", 1_000_000, **extra)])
    user = _registered(make_user, db, api, f"av-ex-{because.replace(' ', '')}@test.com")
    values = st.account_values(db, user.id, client=api)
    excluded = values.accounts[1]
    assert not excluded.counted and because in (excluded.not_counted_because or "").lower()
    assert values.total == 40_000


def test_an_open_investment_account_with_no_category_counts(make_user, db: Session, configured) -> None:
    api = _api([_account("a1", 40_000, status="open", account_category="INVESTMENT"), _account("a2", 1_000, account_category=None)])
    user = _registered(make_user, db, api, "av-cat@test.com")
    assert st.account_values(db, user.id, client=api).total == 41_000


def test_not_linked_says_why(make_user, db: Session, configured, monkeypatch) -> None:
    user = make_user(email="av-unreg@test.com")
    unregistered = st.account_values(db, user.id, client=_api([]))
    assert (unregistered.linked, unregistered.reason, unregistered.total) == (False, "not_registered", None)

    api = _api([])
    registered = _registered(make_user, db, api, "av-empty@test.com")
    empty = st.account_values(db, registered.id, client=api)
    assert (empty.linked, empty.reason, empty.total) == (False, "no_accounts", None)

    monkeypatch.setattr(st.get_settings(), "snaptrade_client_id", "", raising=False)
    off = st.account_values(db, registered.id, client=api)
    assert (off.linked, off.reason) == (False, "not_configured")


def test_the_log_carries_counts_not_values_or_numbers(make_user, db: Session, configured, caplog) -> None:
    api = _api([_account("a1", 40_000.12)])
    user = _registered(make_user, db, api, "av-log@test.com")
    with caplog.at_level("INFO", logger="livermore.snaptrade"):
        st.account_values(db, user.id, client=api)
    text = " ".join(r.getMessage() for r in caplog.records)
    assert "accounts=1" in text
    assert "40000" not in text and "40,000" not in text and "1234" not in text


def test_reading_the_value_touches_nothing_but_the_account_list(make_user, db: Session, configured) -> None:
    api = _api([_account("a1")])
    user = _registered(make_user, db, api, "av-readonly@test.com")
    before = st.get_registration(db, user.id).last_synced_at
    st.account_values(db, user.id, client=api)
    # No trading call, no per-account call, no write.
    assert api.trading.method_calls == []
    assert api.account_information.get_all_account_positions.call_count == 0
    assert st.get_registration(db, user.id).last_synced_at == before


# ── the route ───────────────────────────────────────────────────────────────


@pytest.fixture
def route(db: Session, make_user, configured, monkeypatch):
    """The real app, with the signed-in user and the database swapped in and
    the provider client replaced."""
    state: Dict[str, Any] = {"api": _api([_account("a1")])}
    user = make_user(email="av-route@test.com")
    st.register_user(db, user.id, client=state["api"])
    monkeypatch.setattr(st, "_client", lambda: state["api"])

    def _db():
        yield db

    app.dependency_overrides[get_db] = _db
    app.dependency_overrides[get_current_user] = lambda: user
    yield TestClient(app), state
    app.dependency_overrides.pop(get_db, None)
    app.dependency_overrides.pop(get_current_user, None)


def test_the_route_returns_the_value(route) -> None:
    client, _ = route
    r = client.get("/api/snaptrade/account-value")
    assert r.status_code == 200, r.text
    body = r.json()
    assert body["linked"] is True and body["total"] == 40_000.12 and body["currency"] == "USD"
    assert body["as_of"] == "2026-12-04T21:05:00Z" and body["read_at"]
    assert body["accounts"][0]["counted"] is True


def test_a_provider_failure_is_a_502_with_a_message_not_a_500(route) -> None:
    client, state = route
    state["api"].account_information.list_user_accounts.side_effect = RuntimeError("upstream down")
    r = client.get("/api/snaptrade/account-value")
    assert r.status_code == 502
    assert r.json()["detail"] == "Couldn't read your account value."


def test_unconfigured_is_a_200_not_linked(route, monkeypatch) -> None:
    client, _ = route
    monkeypatch.setattr(st.get_settings(), "snaptrade_client_id", "", raising=False)
    r = client.get("/api/snaptrade/account-value")
    assert r.status_code == 200
    assert r.json()["linked"] is False and r.json()["reason"] == "not_configured" and r.json()["total"] is None


def test_signed_out_is_refused() -> None:
    r = TestClient(app).get("/api/snaptrade/account-value")
    assert r.status_code == 401
