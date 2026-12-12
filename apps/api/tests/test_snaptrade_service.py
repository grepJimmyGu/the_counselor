"""SnapTrade read-only service (slice 3).

Covers the two things that would be expensive to get wrong: the per-user
secret is never stored in the clear, and the feature refuses to operate
rather than degrading when it is not configured.

Every SnapTrade call is injected, so nothing here touches the network.
"""

from __future__ import annotations

import json
from unittest.mock import MagicMock, patch

import pytest
from cryptography.fernet import Fernet
from sqlalchemy.orm import Session

from app.models.snaptrade_user import SnapTradeUser
from app.services import snaptrade_service as st


@pytest.fixture
def configured(monkeypatch):
    """A fully-configured feature with a throwaway Fernet key."""
    key = Fernet.generate_key().decode()
    s = st.get_settings()
    monkeypatch.setattr(s, "snaptrade_client_id", "cid", raising=False)
    monkeypatch.setattr(s, "snaptrade_consumer_key", "ckey", raising=False)
    monkeypatch.setattr(s, "snaptrade_encryption_key", key, raising=False)
    return key


def _api(**overrides) -> MagicMock:
    api = MagicMock()
    api.authentication.register_snap_trade_user.return_value = {
        "userId": "u1", "userSecret": "SECRET-VALUE",
    }
    api.authentication.login_snap_trade_user.return_value = {
        "redirectURI": "https://app.snaptrade.com/connect/abc123",
    }
    api.account_information.list_user_accounts.return_value = [{"id": "acct-1"}]
    api.account_information.get_all_account_positions.return_value = [{
        "symbol": {"symbol": {"symbol": "NVDA"}},
        "units": 120, "average_purchase_price": 118.40,
        "price": 108.93, "open_pnl": -1136.4,
    }]
    for k, v in overrides.items():
        setattr(api, k, v)
    return api


# ── configuration ───────────────────────────────────────────────────────────


def test_reports_unconfigured_when_env_is_absent(monkeypatch):
    s = st.get_settings()
    monkeypatch.setattr(s, "snaptrade_client_id", "", raising=False)
    assert st.is_configured() is False


def test_configuration_is_all_or_nothing(monkeypatch, configured):
    """Two of three is not "mostly working" — without the encryption key
    the only way to proceed would be storing a brokerage credential in the
    clear, which is worse than the feature being off."""
    s = st.get_settings()
    monkeypatch.setattr(s, "snaptrade_encryption_key", "", raising=False)
    assert st.is_configured() is False


def test_refuses_to_build_a_client_when_unconfigured(monkeypatch):
    s = st.get_settings()
    monkeypatch.setattr(s, "snaptrade_client_id", "", raising=False)
    with pytest.raises(st.SnapTradeNotConfigured):
        st._client()


# ── the secret ──────────────────────────────────────────────────────────────


def test_secret_round_trips(configured):
    token = st.encrypt_secret("SECRET-VALUE")
    assert token != "SECRET-VALUE"
    assert st.decrypt_secret(token) == "SECRET-VALUE"


def test_REGRESSION_the_stored_secret_is_never_plaintext(
    make_user, db: Session, configured
) -> None:
    """The whole reason for the encrypted column. `userSecret` cannot be
    re-derived — it IS the user's identity to SnapTrade — so it must be
    stored, and a credential to somebody's brokerage connection should be
    useless to anyone who gets a copy of the database."""
    user = make_user(email="st-secret@test.com")
    row = st.register_user(db, user.id, client=_api())

    stored = db.get(SnapTradeUser, row.id)
    assert "SECRET-VALUE" not in stored.user_secret_encrypted
    assert st.decrypt_secret(stored.user_secret_encrypted) == "SECRET-VALUE"


# ── registration ────────────────────────────────────────────────────────────


def test_registration_is_idempotent(make_user, db: Session, configured) -> None:
    """Re-registering would issue a NEW userSecret and orphan every
    connection the user had already authorised — the old secret stops
    working and their brokers silently detach."""
    user = make_user(email="st-idem@test.com")
    api = _api()
    first = st.register_user(db, user.id, client=api)
    second = st.register_user(db, user.id, client=api)

    assert first.id == second.id
    assert api.authentication.register_snap_trade_user.call_count == 1


def test_registration_without_a_secret_raises(make_user, db: Session, configured):
    """A registration we cannot store is not a registration. Better to
    fail loudly than to persist a row whose secret is empty and discover it
    at the first read."""
    user = make_user(email="st-nosecret@test.com")
    api = _api()
    api.authentication.register_snap_trade_user.return_value = {"userId": "u1"}
    with pytest.raises(RuntimeError):
        st.register_user(db, user.id, client=api)


# ── connect + read ──────────────────────────────────────────────────────────


def test_connect_returns_the_portal_url(make_user, db: Session, configured):
    user = make_user(email="st-connect@test.com")
    url = st.connection_portal_url(db, user.id, client=_api())
    assert url.startswith("https://")


def test_positions_map_to_what_declare_position_needs(
    make_user, db: Session, configured
) -> None:
    """The point of the integration. `declare_position` requires symbol,
    shares and entry price; the broker supplies all three, so the manual
    entry that gated the execution loop disappears rather than merely
    getting easier."""
    user = make_user(email="st-pos@test.com")
    api = _api()
    st.register_user(db, user.id, client=api)

    rows = st.list_positions(db, user.id, client=api)
    assert len(rows) == 1
    assert rows[0].symbol == "NVDA"
    assert rows[0].units == 120
    assert rows[0].average_purchase_price == pytest.approx(118.40)


def test_a_broken_account_does_not_lose_the_others(
    make_user, db: Session, configured
) -> None:
    """A user with three brokers connected should not lose sight of all of
    them because one is having a bad morning."""
    user = make_user(email="st-partial@test.com")
    api = _api()
    api.account_information.list_user_accounts.return_value = [
        {"id": "bad"}, {"id": "good"},
    ]
    calls = {"n": 0}

    def _flaky(**kwargs):
        calls["n"] += 1
        if kwargs.get("account_id") == "bad":
            raise RuntimeError("upstream 500")
        return [{
            "symbol": {"symbol": {"symbol": "MSFT"}},
            "units": 10, "average_purchase_price": 400.0,
        }]

    api.account_information.get_all_account_positions.side_effect = _flaky
    st.register_user(db, user.id, client=api)

    rows = st.list_positions(db, user.id, client=api)
    assert [r.symbol for r in rows] == ["MSFT"]
    assert calls["n"] == 2


def test_positions_are_empty_for_an_unregistered_user(
    make_user, db: Session, configured
) -> None:
    user = make_user(email="st-unreg@test.com")
    assert st.list_positions(db, user.id, client=_api()) == []


def test_a_malformed_symbol_drops_one_row_not_the_read(
    make_user, db: Session, configured
) -> None:
    """SnapTrade nests the ticker three levels deep. A shape change upstream
    should cost one position, not the user's whole portfolio view."""
    user = make_user(email="st-badsym@test.com")
    api = _api()
    api.account_information.get_all_account_positions.return_value = [
        {"symbol": None, "units": 5},
        {"symbol": {"symbol": {"symbol": "AAPL"}}, "units": 7,
         "average_purchase_price": 200.0},
    ]
    st.register_user(db, user.id, client=api)

    rows = st.list_positions(db, user.id, client=api)
    assert [r.symbol for r in rows] == ["AAPL"]


def test_a_successful_read_stamps_last_synced(
    make_user, db: Session, configured
) -> None:
    """So the UI can say how fresh the data is rather than implying it is
    live."""
    user = make_user(email="st-sync@test.com")
    api = _api()
    reg = st.register_user(db, user.id, client=api)
    assert reg.last_synced_at is None

    st.list_positions(db, user.id, client=api)
    assert st.get_registration(db, user.id).last_synced_at is not None


# ── the construction the mocks can't cover ──────────────────────────────────


def test_the_real_sdk_client_constructs(configured):
    """Every other test here injects a client, so none of them exercise the
    ONE line that talks to the SDK's constructor — and that line is easy to
    get wrong in a way nothing catches.

    `SnapTrade(...)` accepts `client_id=` and `consumer_key=` as kwargs and
    then raises TypeError telling you to pass them through `auth`. The
    natural-looking call therefore compiles, passes every mocked test, and
    fails the first time a real user clicks Connect.

    Skipped locally when the SDK isn't installed; CI installs
    requirements.txt, so there it actually runs.
    """
    pytest.importorskip("snaptrade_client")
    client = st._client()
    # The groups this service uses must exist on the constructed client.
    assert hasattr(client, "authentication")
    assert hasattr(client, "account_information")


def test_personal_mode_is_selectable(monkeypatch, configured):
    """Which factory applies depends on the SnapTrade plan behind the key.
    Getting it wrong should be an env-var flip, not a redeploy."""
    pytest.importorskip("snaptrade_client")
    s = st.get_settings()
    monkeypatch.setattr(s, "snaptrade_auth_mode", "personal", raising=False)
    assert st._client() is not None


# ── order placement (slice 4c) ──────────────────────────────────────────────


@pytest.fixture
def trading(monkeypatch, configured):
    monkeypatch.setattr(
        st.get_settings(), "snaptrade_trading_enabled", True, raising=False
    )
    return configured


def _trading_api() -> MagicMock:
    # SECTION CORRECTED 2026-08-23, openly per CLAUDE.md. These mocks were
    # set up on `api.trading.symbol_search_user_account`, matching the
    # service — and BOTH were wrong. The method lives on `reference_data`.
    #
    # A MagicMock answers to any attribute you ask it for, so the mock
    # agreed with the mistake and the whole file passed. That is the exact
    # blind spot `test_snaptrade_sdk_contract.py` now covers: it checks
    # every call against the REAL installed SDK rather than against a mock
    # built from the same assumption as the code.
    api = _api()
    api.reference_data.symbol_search_user_account.return_value = [
        {"id": "usym-nvda", "symbol": "NVDA", "description": "NVIDIA Corp"},
    ]
    api.trading.get_order_impact.return_value = {
        "trade": {"id": "trade-1"},
        "estimated_commission": 0.0,
        "remaining_cash": 4200.0,
    }
    api.trading.place_order.return_value = {
        "status": "EXECUTED", "brokerage_order_id": "bk-9",
    }
    return api


def test_REGRESSION_trading_is_off_unless_explicitly_enabled(
    make_user, db: Session, configured
) -> None:
    """Reading holdings and sending orders are different decisions.
    Merging the code must not turn trading on — the flag defaults False and
    is separate from the read-only configuration."""
    user = make_user(email="t-off@test.com")
    assert st.is_trading_enabled() is False
    with pytest.raises(st.TradingDisabled):
        st.preview_order(
            db, user.id, account_id="a1", ticker="NVDA", action="BUY",
            units=1, client=_trading_api(),
        )


def test_preview_prices_the_order_and_returns_a_trade_id(
    make_user, db: Session, trading
) -> None:
    user = make_user(email="t-preview@test.com")
    api = _trading_api()
    st.register_user(db, user.id, client=api)

    out = st.preview_order(
        db, user.id, account_id="a1", ticker="NVDA", action="BUY",
        units=10, client=api,
    )
    assert out["trade_id"] == "trade-1"
    assert out["remaining_cash"] == 4200.0
    # Nothing was sent.
    api.trading.place_order.assert_not_called()


def test_REGRESSION_symbol_resolution_requires_an_EXACT_ticker(
    make_user, db: Session, trading
) -> None:
    """SnapTrade's search is a substring match: "NV" returns NVDA, NVR and
    NVAX. Placing an order against a closest match to save the user a tap
    is not a mistake worth risking."""
    user = make_user(email="t-exact@test.com")
    api = _trading_api()
    api.reference_data.symbol_search_user_account.return_value = [
        {"id": "usym-nvr", "symbol": "NVR"},
        {"id": "usym-nvax", "symbol": "NVAX"},
    ]
    st.register_user(db, user.id, client=api)

    with pytest.raises(RuntimeError, match="not tradable"):
        st.preview_order(
            db, user.id, account_id="a1", ticker="NVDA", action="BUY",
            units=1, client=api,
        )


def test_place_takes_only_a_trade_id(make_user, db: Session, trading) -> None:
    """The signature is the guarantee: there is no way to pass a symbol and
    a quantity to the placing function, so no caller can assemble an order
    and send it in one motion."""
    import inspect

    params = set(inspect.signature(st.place_previewed_order).parameters)
    assert "trade_id" in params
    for forbidden in ("units", "ticker", "symbol", "action", "price"):
        assert forbidden not in params


def test_placing_sends_the_previewed_trade(make_user, db: Session, trading) -> None:
    user = make_user(email="t-place@test.com")
    api = _trading_api()
    st.register_user(db, user.id, client=api)

    out = st.place_previewed_order(db, user.id, "trade-1", client=api)
    assert out["status"] == "EXECUTED"
    _, kwargs = api.trading.place_order.call_args
    assert kwargs["trade_id"] == "trade-1"


def test_preview_rejects_nonsense_before_it_reaches_the_broker(
    make_user, db: Session, trading
) -> None:
    user = make_user(email="t-valid@test.com")
    api = _trading_api()
    st.register_user(db, user.id, client=api)

    for bad in ({"units": 0}, {"units": -5}, {"action": "HODL"}):
        kwargs = {"account_id": "a1", "ticker": "NVDA", "action": "BUY", "units": 1}
        kwargs.update(bad)
        with pytest.raises(ValueError):
            st.preview_order(db, user.id, client=api, **kwargs)
    api.trading.get_order_impact.assert_not_called()


def test_a_preview_with_no_trade_id_is_an_error_not_a_silent_pass(
    make_user, db: Session, trading
) -> None:
    """Without a trade id there is nothing to place. Returning a preview
    that cannot be executed would strand the user at the confirm step."""
    user = make_user(email="t-notrade@test.com")
    api = _trading_api()
    api.trading.get_order_impact.return_value = {"estimated_commission": 0.0}
    st.register_user(db, user.id, client=api)

    with pytest.raises(RuntimeError, match="no trade id"):
        st.preview_order(
            db, user.id, account_id="a1", ticker="NVDA", action="BUY",
            units=1, client=api,
        )


# ── the return path (open-redirect guard) ───────────────────────────────────


def test_a_plain_path_becomes_a_url_on_our_own_origin(configured):
    url = st.return_url_for("/flow/portfolio_mode?connected=1")
    assert url.endswith("/flow/portfolio_mode?connected=1")
    assert url.startswith("http")


@pytest.mark.parametrize("hostile", [
    "https://evil.com/steal",
    "http://evil.com",
    "//evil.com",
    "///evil.com",
    "\\\\evil.com",
    "javascript:alert(1)",
    "/legit\nLocation: https://evil.com",
])
def test_REGRESSION_a_hostile_return_target_never_leaves_our_origin(
    hostile, configured
):
    """`custom_redirect` is where SnapTrade sends a real person immediately
    after we asked them to trust us with a brokerage login. If a caller
    could pass a full URL, that is an open redirect at the single most
    sensitive moment in the product.

    The guard DISCARDS rather than sanitises — half-cleaning a hostile input
    is how this bug class survives review.
    """
    url = st.return_url_for(hostile)
    assert "evil.com" not in url
    assert not url.startswith("javascript:")
    assert "\n" not in url and "\r" not in url


def test_no_path_returns_the_site_root(configured):
    assert st.return_url_for(None).startswith("http")
    assert st.return_url_for("").startswith("http")


def test_the_portal_url_carries_the_return_target(
    make_user, db: Session, configured
) -> None:
    """Without it the user lands wherever SnapTrade defaults to, which for
    someone halfway through the portfolio flow means losing their place
    right after doing the most trust-demanding thing we ask of them."""
    user = make_user(email="st-return@test.com")
    api = _api()
    st.connection_portal_url(
        db, user.id, return_path="/flow/portfolio_mode?connected=1", client=api,
    )
    _, kwargs = api.authentication.login_snap_trade_user.call_args
    assert kwargs["custom_redirect"].endswith("/flow/portfolio_mode?connected=1")


# ── buys are sized in dollars (PRD-41 §8.6) ─────────────────────────────────


def test_a_buy_is_sized_in_dollars_not_shares(make_user, db: Session, configured, trading):
    """`notional_value` goes to SnapTrade natively.

    A sell is sized in shares — you sell what you hold. A buy answers "how
    much of my money", and converting that to a share count ourselves means
    rounding, a stale price, and a number on the ticket that differs from
    what the broker fills. SnapTrade takes the dollar amount directly.
    """
    user = make_user(email="st-notional@test.com")
    api = _trading_api()
    st.register_user(db, user.id, client=api)

    st.preview_order(
        db, user.id, account_id="acct-1", ticker="NVDA",
        action="BUY", notional=2000.0, client=api,
    )
    kwargs = api.trading.get_order_impact.call_args.kwargs
    assert kwargs["notional_value"] == 2000.0
    assert "units" not in kwargs, (
        "sent both a share count and a dollar amount — SnapTrade takes one, "
        "and sending both lets the ticket display one and transmit the other"
    )
    assert kwargs["action"] == "BUY"


def test_a_sell_still_goes_by_share_count(make_user, db: Session, configured, trading):
    user = make_user(email="st-units@test.com")
    api = _trading_api()
    st.register_user(db, user.id, client=api)

    st.preview_order(
        db, user.id, account_id="acct-1", ticker="NVDA",
        action="SELL", units=120, client=api,
    )
    kwargs = api.trading.get_order_impact.call_args.kwargs
    assert kwargs["units"] == 120
    assert "notional_value" not in kwargs


def test_sending_both_sizes_is_refused(make_user, db: Session, configured, trading):
    """The ambiguity is the danger: which one would the broker honour?"""
    user = make_user(email="st-both@test.com")
    api = _trading_api()
    st.register_user(db, user.id, client=api)
    with pytest.raises(ValueError, match="exactly one"):
        st.preview_order(
            db, user.id, account_id="acct-1", ticker="NVDA",
            action="BUY", units=10, notional=2000.0, client=api,
        )


def test_sending_neither_size_is_refused(make_user, db: Session, configured, trading):
    user = make_user(email="st-neither@test.com")
    api = _trading_api()
    st.register_user(db, user.id, client=api)
    with pytest.raises(ValueError, match="exactly one"):
        st.preview_order(
            db, user.id, account_id="acct-1", ticker="NVDA",
            action="BUY", client=api,
        )


def test_accounts_are_listed_so_a_buy_can_choose_one(
    make_user, db: Session, configured,
) -> None:
    """A SELL learns its account from the position being sold. A BUY cannot —
    you do not own the thing yet — so the account list has to be reachable on
    its own, including for a user whose brokerage account is still empty.
    """
    from app.api.routes.snaptrade import snaptrade_accounts

    user = make_user(email="st-accts@test.com")
    api = _api()
    api.account_information.list_user_accounts.return_value = [
        {"id": "acct-1", "name": "Roth", "number": "…8821",
         "institution_name": "Schwab"},
        {"name": "no id — unaddressable"},
    ]
    st.register_user(db, user.id, client=api)

    with patch.object(st, "_client", return_value=api):
        rows = snaptrade_accounts(current_user=user, db=db)

    assert len(rows) == 1, "an account with no id is not an option we can offer"
    assert rows[0].id == "acct-1"
    assert rows[0].institution_name == "Schwab"


# ── the account as the broker sees it (PRD-42) ──────────────────────────────


def _account_api() -> MagicMock:
    api = _api()
    api.account_information.get_account_activities.return_value = {"data": [
        {"id": "a1", "type": "BUY", "symbol": {"symbol": {"symbol": "NVDA"}},
         "units": 10, "price": 118.40, "amount": -1184.0, "fee": 0.0,
         "currency": {"code": "USD"}, "trade_date": "2026-08-20",
         "settlement_date": "2026-08-22", "description": "Bought 10 NVDA"},
        {"id": "a2", "type": "DIVIDEND", "symbol": {"symbol": {"symbol": "KO"}},
         "amount": 42.10, "trade_date": "2026-07-15"},
    ]}
    api.account_information.get_user_account_orders.return_value = [
        {"brokerage_order_id": "o1", "status": "EXECUTED", "symbol": "NVDA"},
    ]
    # The SDK's own shapes (snaptrade-python-sdk 13.0.3): RateOfReturnResponse
    # and AccountValueHistoryResponse. Until G3 these mocks invented
    # `rate_of_return` and `{"data": [{"value": …}]}`, and the tests passed
    # against shapes the broker never sends.
    api.account_information.get_user_account_return_rates.return_value = {
        "data": [
            {"timeframe": "1Y", "return_percent": 18.4,
             "created_date": "2026-08-02T04:00:00Z"},
            {"timeframe": "YTD", "return_percent": -2.35,
             "created_date": "2026-08-02T04:00:00Z"},
        ]}
    api.account_information.get_account_balance_history.return_value = {
        "history": [
            {"date": "2026-07-31", "total_value": "40875.12"},
            {"date": "2026-08-01", "total_value": "41200.00"},
        ],
        "currency": "USD"}
    return api


def test_activities_carry_what_a_person_means_by_when_i_bought_it(
    make_user, db: Session, configured,
) -> None:
    """`trade_date` is when it happened. `settlement_date` is days later and
    is not the answer to "when did I buy this" — both are kept, and the
    consumer picks."""
    user = make_user(email="acct-act@test.com")
    api = _account_api()
    st.register_user(db, user.id, client=api)

    rows = st.list_activities(db, user.id, client=api)
    buy = next(r for r in rows if r.type == "BUY")
    assert buy.symbol == "NVDA"
    assert buy.units == 10 and buy.price == 118.40
    assert buy.trade_date == "2026-08-20"
    assert buy.settlement_date == "2026-08-22"
    assert buy.currency == "USD"


def test_activities_come_back_newest_first(make_user, db: Session, configured):
    user = make_user(email="acct-order@test.com")
    api = _account_api()
    st.register_user(db, user.id, client=api)
    dates = [r.trade_date for r in st.list_activities(db, user.id, client=api)]
    assert dates == sorted(dates, reverse=True)


def test_a_date_window_is_passed_through_not_filtered_here(
    make_user, db: Session, configured,
) -> None:
    """The broker does the filtering. Pulling everything and slicing locally
    would page through years to show a month."""
    user = make_user(email="acct-window@test.com")
    api = _account_api()
    st.register_user(db, user.id, client=api)

    st.list_activities(
        db, user.id, start_date="2026-08-01", end_date="2026-08-31", client=api,
    )
    kwargs = api.account_information.get_account_activities.call_args.kwargs
    assert kwargs["start_date"] == "2026-08-01"
    assert kwargs["end_date"] == "2026-08-31"


def test_a_bare_list_body_is_accepted_as_well_as_a_paginated_one(
    make_user, db: Session, configured,
) -> None:
    """SnapTrade returns {"data": [...]} on the paginated endpoints and a
    bare list on others. Handling only one shape would silently return
    nothing for the other."""
    user = make_user(email="acct-shape@test.com")
    api = _account_api()
    api.account_information.get_account_activities.return_value = [
        {"id": "b1", "type": "SELL", "symbol": {"symbol": {"symbol": "MSFT"}},
         "units": 5, "trade_date": "2026-08-19"},
    ]
    st.register_user(db, user.id, client=api)
    rows = st.list_activities(db, user.id, client=api)
    assert len(rows) == 1 and rows[0].type == "SELL"


def test_one_bad_account_does_not_lose_the_others_history(
    make_user, db: Session, configured,
) -> None:
    """Same rule as positions: three brokers connected, one having a bad
    morning, and the user still sees the other two."""
    user = make_user(email="acct-partial@test.com")
    api = _account_api()
    api.account_information.list_user_accounts.return_value = [
        {"id": "bad"}, {"id": "good"},
    ]

    def _flaky(**kw):
        if kw.get("account_id") == "bad":
            raise RuntimeError("upstream 500")
        return {"data": [{"id": "x", "type": "BUY",
                          "symbol": {"symbol": {"symbol": "AAPL"}},
                          "trade_date": "2026-08-18"}]}

    api.account_information.get_account_activities.side_effect = _flaky
    st.register_user(db, user.id, client=api)
    rows = st.list_activities(db, user.id, client=api)
    assert [r.symbol for r in rows] == ["AAPL"]


def test_performance_is_the_brokers_number_not_ours(
    make_user, db: Session, configured,
) -> None:
    """We do not see deposits and withdrawals, and a return computed without
    them would be worse than one passed through."""
    user = make_user(email="acct-perf@test.com")
    api = _account_api()
    st.register_user(db, user.id, client=api)
    rows = st.get_return_rates(db, user.id, client=api)
    # CHANGED OPENLY (G3): this pinned an invented `rate_of_return: 0.184`.
    # The SDK's field is `return_percent`, in percent units.
    assert rows == [
        {"account_id": "acct-1", "timeframe": "1Y", "return_percent": 18.4,
         "created_date": "2026-08-02T04:00:00Z"},
        {"account_id": "acct-1", "timeframe": "YTD", "return_percent": -2.35,
         "created_date": "2026-08-02T04:00:00Z"},
    ]


def test_orders_and_balance_history_read(make_user, db: Session, configured):
    user = make_user(email="acct-misc@test.com")
    api = _account_api()
    st.register_user(db, user.id, client=api)
    assert st.list_recent_orders(db, user.id, client=api)[0]["status"] == "EXECUTED"
    # CHANGED OPENLY (G3): this pinned an invented {"data": [{"value": …}]}.
    assert st.get_balance_history(db, user.id, client=api) == [
        {"account_id": "acct-1", "date": "2026-07-31", "total_value": 40875.12, "currency": "USD"},
        {"account_id": "acct-1", "date": "2026-08-01", "total_value": 41200.0, "currency": "USD"},
    ]


def test_REGRESSION_balance_history_reads_the_sdks_history_key(
    make_user, db: Session, configured,
) -> None:
    """BUG, found 2026-12-11 building G3.

    SYMPTOM: `GET /api/snaptrade/balance-history` returned [] for every
    account, so the website's "Account value" section never showed.
    CAUSE: `get_balance_history` read `body["data"]`; the SDK's
    AccountValueHistoryResponse has `history` and `currency`, no `data`.
    FIX: read `history`, parse the string `total_value`, carry `currency`.
    """
    user = make_user(email="acct-bal@test.com")
    api = _account_api()
    api.account_information.get_account_balance_history.return_value = {
        "history": [{"date": "2026-08-01", "total_value": "not a number"},
                    {"date": "2026-08-02", "total_value": "41,000"}],
        "currency": "CAD"}
    st.register_user(db, user.id, client=api)
    rows = st.get_balance_history(db, user.id, client=api)
    assert [r["date"] for r in rows] == ["2026-08-01", "2026-08-02"]
    # Unreadable is None, never 0.
    assert [r["total_value"] for r in rows] == [None, None]
    assert {r["currency"] for r in rows} == {"CAD"}
    # The old shape is not read: `data` is not the SDK's key.
    api.account_information.get_account_balance_history.return_value = {
        "data": [{"date": "2026-08-01", "value": 41200.0}]}
    assert st.get_balance_history(db, user.id, client=api) == []


def test_performance_and_balance_routes_serialise_the_declared_fields(
    make_user, db: Session, configured,
) -> None:
    """Through the routes, with their declared models: the same fields reach
    the app's generated client, account_id kept on every row."""
    from unittest.mock import patch as _patch
    from fastapi.encoders import jsonable_encoder
    from app.api.routes.snaptrade import (
        BalancePointView, ReturnRateView, snaptrade_balance_history, snaptrade_performance,
    )

    user = make_user(email="acct-routes@test.com")
    api = _account_api()
    st.register_user(db, user.id, client=api)
    with _patch.object(st, "_client", return_value=api):
        perf = [ReturnRateView(**r) for r in snaptrade_performance(current_user=user, db=db)]
        bal = [BalancePointView(**r) for r in snaptrade_balance_history(current_user=user, db=db)]
    assert jsonable_encoder(perf[0]) == {
        "account_id": "acct-1", "timeframe": "1Y", "return_percent": 18.4,
        "created_date": "2026-08-02T04:00:00Z"}
    assert jsonable_encoder(bal[-1]) == {
        "account_id": "acct-1", "date": "2026-08-01", "total_value": 41200.0, "currency": "USD"}


def test_an_unregistered_user_reads_empty_rather_than_erroring(
    make_user, db: Session, configured,
) -> None:
    user = make_user(email="acct-unreg@test.com")
    api = _account_api()
    assert st.list_activities(db, user.id, client=api) == []
    assert st.get_return_rates(db, user.id, client=api) == []
    assert st.get_balance_history(db, user.id, client=api) == []


def test_behavior_endpoint_reads_the_record_back(
    make_user, db: Session, configured,
) -> None:
    """End to end through the route: activities -> FIFO -> the summary a user
    reads. Two round trips, one win and one loss, held for very different
    lengths — the shape the disposition-effect line is about."""
    from unittest.mock import patch as _patch
    from app.api.routes.snaptrade import snaptrade_behavior

    user = make_user(email="behav@test.com")
    api = _api()
    api.account_information.get_account_activities.return_value = {"data": [
        {"id": "1", "type": "BUY", "symbol": {"symbol": {"symbol": "NVDA"}},
         "units": 10, "price": 100.0, "trade_date": "2026-01-01"},
        {"id": "2", "type": "SELL", "symbol": {"symbol": {"symbol": "NVDA"}},
         "units": 10, "price": 110.0, "trade_date": "2026-01-06"},
        {"id": "3", "type": "BUY", "symbol": {"symbol": {"symbol": "MSFT"}},
         "units": 10, "price": 100.0, "trade_date": "2026-01-01"},
        {"id": "4", "type": "SELL", "symbol": {"symbol": {"symbol": "MSFT"}},
         "units": 10, "price": 90.0, "trade_date": "2026-04-01"},
    ]}
    st.register_user(db, user.id, client=api)

    with _patch.object(st, "_client", return_value=api):
        out = snaptrade_behavior(current_user=user, db=db)

    assert out.round_trips == 2
    assert out.wins == 1 and out.losses == 1
    assert out.realised_pnl == 0.0
    assert out.avg_holding_days_winners == 5
    assert out.avg_holding_days_losers == 90
    assert out.holds_losers_longer is True
    assert {s.symbol for s in out.top_symbols_by_trades} == {"NVDA", "MSFT"}


def test_REGRESSION_a_dollar_sized_buy_previews_without_a_500(
    make_user, db: Session, configured, trading,
) -> None:
    """PRODUCTION BUG, 2026-08-26. Every dollar-sized buy 500'd here.

    SYMPTOM: `POST /api/snaptrade/orders/preview` returned 500 for every BUY
    the moment `SNAPTRADE_TRADING_ENABLED` was turned on. Sells were fine.

    CAUSE: `place-order.tsx` sizes a BUY in dollars and sends `notional`.
    `preview_order` echoed back the *input* `units`, which is None on that
    path, and `PreviewOrderResponse.units` was a required `float`. Pydantic
    rejected the response and the `return` sat outside the try/except, so it
    surfaced as a bare 500 rather than the route's own 502.

    WHY NO TEST CAUGHT IT: every `notional` test above calls the SERVICE,
    which returns its dict happily. The response model is the route's, and
    nothing exercised the route. This test does — through the real handler.
    """
    from app.api.routes.snaptrade import PreviewOrderRequest, preview_order

    user = make_user(email="st-notional-500@test.com")
    api = _trading_api()
    # The broker prices the dollar amount and reports the share count back.
    api.trading.get_order_impact.return_value = {
        "trade": {"id": "trade-1", "units": 16.4},
        "estimated_commission": 0.0,
        "remaining_cash": 4200.0,
    }
    st.register_user(db, user.id, client=api)

    with patch.object(st, "_client", return_value=api):
        out = preview_order(
            payload=PreviewOrderRequest(
                account_id="acct-1", symbol="NVDA", action="BUY",
                notional=2000.0,
            ),
            current_user=user, db=db,
        )

    # The broker's own share count, not the None we sent it.
    assert out.units == 16.4
    assert out.trade_id == "trade-1"


def test_a_dollar_buy_still_previews_when_the_broker_reports_no_units(
    make_user, db: Session, configured, trading,
) -> None:
    """SnapTrade's own schema types `ManualTrade.units` as `UnitsNullable`,
    so a required float was never right. A ticket with no share count is
    honest — the user sized this order in dollars — and the frontend already
    guards on it. A 500 is not."""
    from app.api.routes.snaptrade import PreviewOrderRequest, preview_order

    user = make_user(email="st-no-units@test.com")
    api = _trading_api()          # trade carries no `units` at all
    st.register_user(db, user.id, client=api)

    with patch.object(st, "_client", return_value=api):
        out = preview_order(
            payload=PreviewOrderRequest(
                account_id="acct-1", symbol="NVDA", action="BUY",
                notional=2000.0,
            ),
            current_user=user, db=db,
        )

    assert out.units is None
    assert out.symbol == "NVDA"


def test_a_share_sized_sell_still_reports_the_shares_it_was_given(
    make_user, db: Session, configured, trading,
) -> None:
    """The fix must not quietly drop the number on the path that worked."""
    from app.api.routes.snaptrade import PreviewOrderRequest, preview_order

    user = make_user(email="st-sell-units@test.com")
    api = _trading_api()
    st.register_user(db, user.id, client=api)

    with patch.object(st, "_client", return_value=api):
        out = preview_order(
            payload=PreviewOrderRequest(
                account_id="acct-1", symbol="NVDA", action="SELL", units=25,
            ),
            current_user=user, db=db,
        )

    assert out.units == 25

# ── activities pagination (PRD-43a slice 1) ─────────────────────────────────


def _activity(i: int, day: str, symbol: str = "NVDA") -> dict:
    return {
        "id": f"act-{i}", "type": "BUY",
        "symbol": {"symbol": {"symbol": symbol}},
        "units": 1, "price": 100.0 + i, "trade_date": day,
    }


def _paged_api(pages: list) -> MagicMock:
    """A broker that answers `offset` honestly, the way the real one does.

    The response envelope is `{data: [...], pagination: {offset, limit,
    total}}` — verified against `PaginatedUniversalActivity` in
    snaptrade-python-sdk 13.0.3, not assumed.
    """
    api = _api()
    flat = [row for page in pages for row in page]

    def _get(**kwargs):
        off = int(kwargs.get("offset") or 0)
        lim = int(kwargs.get("limit") or 250)
        return {
            "data": flat[off:off + lim],
            "pagination": {"offset": off, "limit": lim, "total": len(flat)},
        }

    api.account_information.get_account_activities.side_effect = _get
    return api


def test_REGRESSION_a_multi_year_history_is_not_silently_truncated(
    make_user, db: Session, configured,
) -> None:
    """PRD-43a slice 1. `list_activities` made ONE call per account with no
    loop, so an active trader's window returned whatever single page the
    broker chose and the rest vanished without a log line.

    Fails on the pre-fix code: it returns 2 of 5.
    """
    user = make_user(email="st-page@test.com")
    pages = [
        [_activity(0, "2026-08-01"), _activity(1, "2026-07-01")],
        [_activity(2, "2026-06-01"), _activity(3, "2026-05-01")],
        [_activity(4, "2026-04-01")],
    ]
    api = _paged_api(pages)
    st.register_user(db, user.id, client=api)

    out = st.list_activities(db, user.id, limit=2, client=api)

    assert len(out) == 5
    assert [a.activity_id for a in out] == [f"act-{i}" for i in range(5)]


def test_ordering_holds_across_a_page_boundary(
    make_user, db: Session, configured,
) -> None:
    """The broker is under no obligation to return newest-first, and the
    pages arrive in its order. Sorting after accumulating everything is what
    makes "newest first" a promise rather than a coincidence."""
    user = make_user(email="st-page-order@test.com")
    pages = [
        [_activity(0, "2026-01-05"), _activity(1, "2026-03-05")],   # oldest first
        [_activity(2, "2026-02-05"), _activity(3, "2026-08-05")],
    ]
    api = _paged_api(pages)
    st.register_user(db, user.id, client=api)

    out = st.list_activities(db, user.id, limit=2, client=api)

    assert [a.trade_date for a in out] == [
        "2026-08-05", "2026-03-05", "2026-02-05", "2026-01-05",
    ]


def test_a_row_repeated_across_pages_is_counted_once(
    make_user, db: Session, configured,
) -> None:
    """Offset pagination over a feed that is still being written can hand
    back the same row twice. Counting it twice would double a buy, and every
    measurement downstream reads these rows as decisions."""
    user = make_user(email="st-page-dupe@test.com")
    api = _api()
    calls = {"n": 0}

    def _get(**kwargs):
        calls["n"] += 1
        if calls["n"] == 1:
            return {"data": [_activity(0, "2026-08-01"), _activity(1, "2026-07-01")],
                    "pagination": {"offset": 0, "limit": 2, "total": 3}}
        return {"data": [_activity(1, "2026-07-01"), _activity(2, "2026-06-01")],
                "pagination": {"offset": 2, "limit": 2, "total": 3}}

    api.account_information.get_account_activities.side_effect = _get
    st.register_user(db, user.id, client=api)

    out = st.list_activities(db, user.id, limit=2, client=api)

    assert [a.activity_id for a in out] == ["act-0", "act-1", "act-2"]


def test_a_runaway_feed_stops_and_says_so(
    make_user, db: Session, configured, caplog,
) -> None:
    """A broker that never reports a total and never returns a short page
    would loop forever. The cap is not the interesting part — the log line
    is, because a truncated history that nobody knows about is exactly the
    failure this slice exists to remove."""
    user = make_user(email="st-page-runaway@test.com")
    api = _api()
    api.account_information.get_account_activities.side_effect = (
        lambda **kw: {"data": [_activity(int(kw.get("offset") or 0), "2026-08-01")]}
    )
    st.register_user(db, user.id, client=api)

    with caplog.at_level("WARNING"):
        out = st.list_activities(db, user.id, limit=1, client=api)

    assert len(out) == st._MAX_ACTIVITY_PAGES
    assert any("_MAX_ACTIVITY_PAGES" in r.message or "truncat" in r.message.lower()
               for r in caplog.records), "a truncated history must not be silent"


def test_a_bare_list_response_still_works(
    make_user, db: Session, configured,
) -> None:
    """Some SDK builds return a bare list rather than the paginated
    envelope. One page, no pagination block, no crash."""
    user = make_user(email="st-page-bare@test.com")
    api = _api()
    api.account_information.get_account_activities.return_value = [
        _activity(0, "2026-08-01"), _activity(1, "2026-07-01"),
    ]
    st.register_user(db, user.id, client=api)

    out = st.list_activities(db, user.id, client=api)
    assert len(out) == 2


def test_the_behavior_route_actually_reads_through_the_ledger(
    make_user, db: Session, configured,
) -> None:
    """REACHABILITY, not arithmetic. `portfolio_ledger_service` is covered by
    its own suite; what this pins is that the shipped endpoint CALLS it.

    Five times now a capability has landed in a service and no surface has
    reached it. The ledger tests all construct their own preconditions, so
    none of them would notice if this route went on matching raw units — and
    the symptom would be a 90% loss on a user's screen, which reads exactly
    like a real finding.
    """
    from datetime import date as _date, datetime as _dt
    from unittest.mock import patch as _patch

    from app.api.routes.snaptrade import snaptrade_behavior
    from app.models.price_bar import PriceBar

    user = make_user(email="behav-split@test.com")

    # NVDA splits 10:1 on 2026-03-02.
    db.add(PriceBar(
        symbol="NVDA", trading_date=_date(2026, 3, 2),
        open=100.0, high=101.0, low=99.0, close=100.0, adjusted_close=100.0,
        volume=1_000_000, dividend_amount=0.0, split_coefficient=10.0,
        source="alpha_vantage", fetched_at=_dt.utcnow(),
    ))
    db.commit()

    api = _api()
    # Bought 10 at $1,000 before the split, sold 100 at $100 after it.
    # $10,000 in, $10,000 out — the money never moved.
    api.account_information.get_account_activities.return_value = {"data": [
        {"id": "1", "type": "BUY", "symbol": {"symbol": {"symbol": "NVDA"}},
         "units": 10, "price": 1000.0, "trade_date": "2026-01-05"},
        {"id": "2", "type": "SELL", "symbol": {"symbol": {"symbol": "NVDA"}},
         "units": 100, "price": 100.0, "trade_date": "2026-06-05"},
    ]}
    st.register_user(db, user.id, client=api)

    with _patch.object(st, "_client", return_value=api):
        out = snaptrade_behavior(current_user=user, db=db)

    # Matched raw, this reports one round trip at −$9,000 and 90 orphaned
    # shares. Through the ledger it is one flat round trip.
    assert out.round_trips == 1
    assert abs(out.realised_pnl) < 0.01
    assert out.unmatched_sells == 0
    assert out.splits_seen == 1
    assert out.splits_adjusted == 1
    assert out.symbols_included == 1
    assert out.excluded == []


def test_the_behavior_route_reports_a_symbol_it_could_not_reconcile(
    make_user, db: Session, configured,
) -> None:
    """The other half: when neither matching reconciles, the endpoint names
    the symbol rather than publishing the smaller wrong number."""
    from datetime import date as _date, datetime as _dt
    from unittest.mock import patch as _patch

    from app.api.routes.snaptrade import snaptrade_behavior
    from app.models.price_bar import PriceBar

    user = make_user(email="behav-unrec@test.com")
    db.add(PriceBar(
        symbol="NVDA", trading_date=_date(2026, 3, 2),
        open=100.0, high=101.0, low=99.0, close=100.0, adjusted_close=100.0,
        volume=1_000_000, dividend_amount=0.0, split_coefficient=10.0,
        source="alpha_vantage", fetched_at=_dt.utcnow(),
    ))
    db.commit()

    api = _api()
    # A sell of a position opened before the window, on a symbol that split.
    api.account_information.get_account_activities.return_value = {"data": [
        {"id": "1", "type": "SELL", "symbol": {"symbol": {"symbol": "NVDA"}},
         "units": 50, "price": 100.0, "trade_date": "2026-06-05"},
    ]}
    st.register_user(db, user.id, client=api)

    with _patch.object(st, "_client", return_value=api):
        out = snaptrade_behavior(current_user=user, db=db)

    assert out.excluded == [["NVDA", "split_unreconciled"]]
    assert out.symbols_included == 0
    assert out.symbols_total == 1
    assert out.round_trips == 0


def test_the_behavior_route_prices_the_exit_gap_and_the_fills(
    make_user, db: Session, configured,
) -> None:
    """REACHABILITY for M1 and M4. Both are covered by their own suite; this
    pins that the shipped endpoint calls them and that the numbers reach the
    response — the failure mode this codebase keeps repeating."""
    from datetime import date as _date, datetime as _dt
    from unittest.mock import patch as _patch

    from app.api.routes.snaptrade import snaptrade_behavior
    from app.models.price_bar import PriceBar

    user = make_user(email="behav-m1m4@test.com")

    # Traded on 2026-02-01 with a $90-$110 range; NVDA is $150 now.
    for day, hi, lo, close in [
        ("2026-02-01", 110.0, 90.0, 100.0),
        ("2026-08-26", 152.0, 148.0, 150.0),
    ]:
        db.add(PriceBar(
            symbol="NVDA", trading_date=_date.fromisoformat(day),
            open=100.0, high=hi, low=lo, close=close, adjusted_close=close,
            volume=1_000_000, dividend_amount=0.0, split_coefficient=1.0,
            source="alpha_vantage", fetched_at=_dt.utcnow(),
        ))
    db.commit()

    api = _api()
    api.account_information.get_account_activities.return_value = {"data": [
        {"id": "1", "type": "BUY", "symbol": {"symbol": {"symbol": "NVDA"}},
         "units": 100, "price": 110.0, "trade_date": "2026-02-01", "fee": 5.0},
        {"id": "2", "type": "SELL", "symbol": {"symbol": {"symbol": "NVDA"}},
         "units": 100, "price": 110.0, "trade_date": "2026-02-01", "fee": 5.0},
    ]}
    st.register_user(db, user.id, client=api)

    with _patch.object(st, "_client", return_value=api):
        out = snaptrade_behavior(current_user=user, db=db)

    # M1: sold 100 at $110, now $150 -> holding was worth $4,000 more.
    assert out.exit_gap is not None
    assert out.exit_gap.dollars == 4000.0
    assert out.exit_gap.is_material is True
    assert out.exit_gap.as_of == "2026-08-26"

    # M4: both fills at $110 on a $90-$110 day -> the top of the range.
    assert out.execution is not None
    assert out.execution.buy_percentile == 1.0
    assert out.execution.buy_dollars == 1000.0      # 100 x (110 - 100)
    assert out.execution.sell_dollars == -1000.0    # sold ABOVE the midpoint

    # Roll-up: exit gap + fees + the BUY half only. The sell half is an
    # alternative to M1, not an addition — see `recoverable()`.
    assert out.recoverable is not None
    assert out.recoverable.dollars == 4000.0 + 10.0 + 1000.0
    assert out.recoverable.components == ["exit_gap", "fees", "execution"]

    assert "exit_rule" in out.remedies


def test_the_behavior_route_survives_having_no_price_data_at_all(
    make_user, db: Session, configured,
) -> None:
    """The description of what someone did stands on its own. Losing the
    pricing must cost the headline, not the page — and it must not 500."""
    from unittest.mock import patch as _patch
    from app.api.routes.snaptrade import snaptrade_behavior

    user = make_user(email="behav-nobars@test.com")
    api = _api()
    api.account_information.get_account_activities.return_value = {"data": [
        {"id": "1", "type": "BUY", "symbol": {"symbol": {"symbol": "ZZZZ"}},
         "units": 10, "price": 100.0, "trade_date": "2026-01-05"},
        {"id": "2", "type": "SELL", "symbol": {"symbol": {"symbol": "ZZZZ"}},
         "units": 10, "price": 130.0, "trade_date": "2026-06-05"},
    ]}
    st.register_user(db, user.id, client=api)

    with _patch.object(st, "_client", return_value=api):
        out = snaptrade_behavior(current_user=user, db=db)

    assert out.round_trips == 1
    assert out.realised_pnl == 300.0
    assert out.exit_gap.dollars == 0.0
    assert out.exit_gap.excluded == [["ZZZZ", "no_price_history"]]
    assert out.recoverable.dollars == 0.0
    assert out.remedies == []


# ── positions parsing (production shape) ────────────────────────────────────


def _REAL_POSITIONS_BODY() -> dict:
    """The shape SnapTrade actually returns, captured from production
    2026-08-27 against a live Schwab account.

    Two things in here broke `list_positions`, and neither is visible from a
    mock built out of the same assumption the code was written from:

      1. The payload is an ENVELOPE — `{"results": [...], "data_freshness":
         {...}}` — not a bare list. Iterating it yields the two KEY STRINGS.
      2. The ticker lives at `instrument.symbol`, not `symbol`; the cost basis
         is `cost_basis`, not `average_purchase_price`; there is no `open_pnl`
         at all; and `units`/`price` arrive as STRINGS.
    """
    return {
        "results": [
            {
                "instrument": {
                    "kind": "equity", "symbol": "NVDA", "raw_symbol": "NVDA",
                    "description": "NVIDIA Corp", "currency": "USD",
                },
                "units": "120", "price": "121.05", "cost_basis": "118.40",
                "currency": "USD", "cash_equivalent": False,
            },
            {
                "instrument": {
                    "kind": "mutualfund", "symbol": "SWVXX",
                    "description": "Schwab Value Advantage Money Fund",
                },
                "units": "20125.11", "price": "1", "cost_basis": "1",
                "currency": "USD", "cash_equivalent": True,
            },
        ],
        "data_freshness": {"as_of": "2026-08-27T10:00:05Z"},
    }


def test_REGRESSION_positions_parse_the_envelope_the_broker_actually_sends(
    make_user, db: Session, configured,
) -> None:
    """PRODUCTION BUG, found 2026-08-27 by trying to read a real book.

    SYMPTOM: `/account/brokerage`'s holdings table was empty for every user,
    and `/account/positions`' "At your brokerage" section showed the connect
    prompt as though no broker were attached.

    CAUSE: `for pos in _body(resp) or []` iterated an envelope DICT, so `pos`
    was the string "results". `_symbol_of("results")` raised AttributeError,
    the per-account `except Exception` swallowed it, and the account was
    skipped — leaving `list_positions` returning [] with a log line and no
    user-visible error.

    WHY THE SUITE WAS GREEN: every existing test mocks
    `get_all_account_positions` with a bare list of flat dicts — the shape the
    code was written to expect. The mock agreed with the mistake. This fixture
    is the real payload instead. Trap #14's exact shape.
    """
    user = make_user(email="pos-envelope@test.com")
    api = _api()
    api.account_information.get_all_account_positions.return_value = (
        _REAL_POSITIONS_BODY()
    )
    st.register_user(db, user.id, client=api)

    out = st.list_positions(db, user.id, client=api)

    assert [p.symbol for p in out] == ["NVDA", "SWVXX"]
    nvda = out[0]
    assert nvda.units == 120.0                    # from the STRING "120"
    assert nvda.average_purchase_price == 118.40  # from `cost_basis`
    assert nvda.last_price == 121.05
    assert nvda.cash_equivalent is False


def test_positions_carry_the_brokers_own_cash_equivalent_flag(
    make_user, db: Session, configured,
) -> None:
    """A money-market fund is where cash sits, not a position someone sized.

    The broker tells us directly — `cash_equivalent: true` — which is better
    than any ticker list we could maintain. Surfaced rather than filtered:
    the holdings table SHOULD show a $20k sweep balance, while every
    behavioural analytic must exclude it (PRD-43a §3.8.4).
    """
    user = make_user(email="pos-cash@test.com")
    api = _api()
    api.account_information.get_all_account_positions.return_value = (
        _REAL_POSITIONS_BODY()
    )
    st.register_user(db, user.id, client=api)

    out = st.list_positions(db, user.id, client=api)
    by_sym = {p.symbol: p for p in out}
    assert by_sym["SWVXX"].cash_equivalent is True
    assert by_sym["NVDA"].cash_equivalent is False
    assert [p.symbol for p in out if not p.cash_equivalent] == ["NVDA"]


def test_positions_carry_the_instrument_kind_and_the_brokers_time(
    make_user, db: Session, configured,
) -> None:
    """Revamp H3: counting share holdings needs what the broker says each
    instrument is, and R68 needs when the broker read them. Both are on the
    live envelope (SDK 13.0.3: `AccountPosition.instrument.kind`,
    `AllAccountPositionsResponse.data_freshness.as_of`); passed through as
    sent, no mapping."""
    user = make_user(email="pos-kind@test.com")
    api = _api()
    api.account_information.get_all_account_positions.return_value = (
        _REAL_POSITIONS_BODY()
    )
    st.register_user(db, user.id, client=api)

    out = {p.symbol: p for p in st.list_positions(db, user.id, client=api)}
    assert (out["NVDA"].kind, out["SWVXX"].kind) == ("equity", "mutualfund")
    assert out["NVDA"].as_of == out["SWVXX"].as_of == "2026-08-27T10:00:05Z"


def test_the_positions_route_serialises_kind_and_as_of(
    make_user, db: Session, configured,
) -> None:
    from unittest.mock import patch as _patch
    from app.api.routes.snaptrade import snaptrade_positions

    user = make_user(email="pos-kind-route@test.com")
    api = _api()
    api.account_information.get_all_account_positions.return_value = {
        "results": [{"instrument": {"kind": "Stock", "symbol": "AAPL", "raw_symbol": "AAPL"},
                     "units": "5", "price": "200", "cost_basis": "150", "cash_equivalent": False},
                    {"instrument": {"kind": "option", "symbol": "AAPL  270115C00200000"},
                     "units": "1", "price": "12", "cost_basis": "10", "cash_equivalent": False}],
        "data_freshness": {"as_of": "2026-12-11T21:00:00Z"},
    }
    st.register_user(db, user.id, client=api)
    with _patch.object(st, "_client", return_value=api):
        rows = snaptrade_positions(current_user=user, db=db)
    assert [(r.kind, r.as_of) for r in rows] == [
        ("stock", "2026-12-11T21:00:00Z"), ("option", "2026-12-11T21:00:00Z"),
    ]


def test_positions_still_accept_a_bare_list_body(
    make_user, db: Session, configured,
) -> None:
    """Some SDK builds return a bare list with no envelope. The envelope fix
    must not break the shape that was already working."""
    user = make_user(email="pos-bare@test.com")
    api = _api()
    api.account_information.get_all_account_positions.return_value = [
        {"symbol": {"symbol": {"symbol": "MSFT"}}, "units": 10,
         "average_purchase_price": 400.0, "price": 410.0, "open_pnl": 100.0},
    ]
    st.register_user(db, user.id, client=api)

    out = st.list_positions(db, user.id, client=api)
    assert [p.symbol for p in out] == ["MSFT"]
    assert out[0].average_purchase_price == 400.0
    assert out[0].open_pnl == 100.0
    # The older flat shape names no instrument kind and no broker time.
    assert out[0].kind is None and out[0].as_of is None


def test_a_position_with_no_resolvable_ticker_is_skipped_not_raised(
    make_user, db: Session, configured,
) -> None:
    """A shape change should drop ONE position, not take the account down —
    which is what `_symbol_of`'s docstring already promised and what the
    envelope bug turned into an account-wide failure."""
    user = make_user(email="pos-noticker@test.com")
    api = _api()
    api.account_information.get_all_account_positions.return_value = {
        "results": [
            {"instrument": {"description": "no symbol here"}, "units": "5"},
            {"instrument": {"symbol": "AAPL"}, "units": "3", "price": "200"},
        ],
    }
    st.register_user(db, user.id, client=api)

    out = st.list_positions(db, user.id, client=api)
    assert [p.symbol for p in out] == ["AAPL"]


# ── an empty read and a failed read are different claims ────────────────────


def _reg(db: Session, configured, user):
    """Register the user so `_each_account` yields. Uses the service's own
    `register_user` so the row is built the way production builds it."""
    return st.register_user(db, user.id, client=_api())


def test_activities_RAISE_when_every_account_fails_rather_than_look_empty(
    db: Session, make_user, configured,
):
    """The bug, 2026-09-07. SnapTrade returned `401 Invalid timestamp`; the
    per-account handler logged it and moved on; `out` stayed empty; the route
    computed `round_trips == 0`; and the panel told the user

        "No trades in this window."

    A transient auth failure was rendered as a confident statement about
    their account. `[]` has to mean "we looked and there is nothing" — if it
    can also mean "we could not look", every number downstream is unfalsifiable.
    """
    user = make_user()
    _reg(db, configured, user)
    api = _api()
    api.account_information.get_user_account_activities.side_effect = RuntimeError("401")
    api.account_information.get_account_activities.side_effect = RuntimeError("401")

    with pytest.raises(st.SnapTradeReadFailed):
        st.list_activities(db, user.id, client=api)


def test_positions_RAISE_when_every_account_fails(db: Session, make_user, configured):
    """Same hole, same consequence: an empty holdings list reads as "you own
    nothing", which is a worse thing to say wrongly than "we couldn't load"."""
    user = make_user()
    _reg(db, configured, user)
    api = _api()
    api.account_information.get_all_account_positions.side_effect = RuntimeError("401")

    with pytest.raises(st.SnapTradeReadFailed):
        st.list_positions(db, user.id, client=api)


def test_ONE_bad_broker_does_not_lose_the_others(db: Session, make_user, configured):
    """The deliberate design this fix must not undo: someone with two brokers
    connected should not lose sight of both because one is having a bad
    morning. Partial data is returned — and the failure is logged."""
    user = make_user()
    _reg(db, configured, user)
    api = _api()
    api.account_information.list_user_accounts.return_value = [
        {"id": "acct-good"}, {"id": "acct-bad"},
    ]

    def positions(*_a, account_id=None, **_k):
        if account_id == "acct-bad":
            raise RuntimeError("broker down")
        return [{"symbol": {"symbol": {"symbol": "NVDA"}}, "units": 10}]

    api.account_information.get_all_account_positions.side_effect = positions
    rows = st.list_positions(db, user.id, client=api)
    assert [r.symbol for r in rows] == ["NVDA"]


def test_a_user_with_no_connected_accounts_still_gets_an_empty_list(
    db: Session, make_user, configured,
):
    """`[]` keeps its honest meaning. Nothing failed here — there is genuinely
    nothing to read — so this must NOT raise."""
    user = make_user()
    _reg(db, configured, user)
    api = _api()
    api.account_information.list_user_accounts.return_value = []
    assert st.list_positions(db, user.id, client=api) == []
    assert st.list_activities(db, user.id, client=api) == []


def test_a_genuinely_empty_account_is_not_an_error(db: Session, make_user, configured):
    """An account that returns zero rows is a real answer, not a failure."""
    user = make_user()
    _reg(db, configured, user)
    api = _api()
    api.account_information.get_all_account_positions.return_value = []
    assert st.list_positions(db, user.id, client=api) == []


# ── a read-only link, and turning trading on for it (2026-11-23) ───────────
#
# PRODUCTION BUG. Every order preview failed for every user, with "Your
# brokerage didn't answer. Try again in a moment." on the ticket.
#
# SYMPTOM: `POST /api/snaptrade/orders/preview` returned 502 on Jimmy's own
# Schwab account. The brokerage HAD answered: SnapTrade's body was
# `{"detail": "Trading permissions have not been enabled. Please reconnect to
# enable trade permission.", "status_code": 403, "code": "3007"}`.
#
# CAUSE, two parts. (1) `connection_portal_url` never sent `connection_type`,
# and SnapTrade's default is `read`, so no connection made through Livermore
# could ever place an order. The order path had "never executed against the
# live API" (test_snaptrade_sdk_contract.py), which is how this went unseen.
# (2) The route answered with `detail=str(exc)`: the status line, every
# response header and the body. The app rightly refuses to print that, so it
# fell back to a sentence that blamed the broker for silence.
#
# FIX: the connect link can re-authorise an account's connection with trading
# asked for (SnapTrade's documented upgrade: `reconnect` + `trade`), and the
# preview route says which refusal it got, in a sentence.


class _SdkRefusal(Exception):
    """Shaped like the SDK's `ApiException`: a status, and a parsed body."""

    def __init__(self, status: int, body) -> None:
        super().__init__(f"({status})\nReason: Forbidden\nHTTP response headers: ...")
        self.status = status
        self.body = body


_READ_ONLY = {
    "detail": "Trading permissions have not been enabled. "
              "Please reconnect to enable trade permission.",
    "status_code": 403,
    "code": "3007",
}


def _linked_api() -> MagicMock:
    api = _trading_api()
    api.account_information.list_user_accounts.return_value = [
        {"id": "acct-1", "brokerage_authorization": "conn-schwab"},
        {"id": "acct-2", "brokerage_authorization": {"id": "conn-fidelity"}},
    ]
    return api


def test_REGRESSION_a_plain_connect_still_asks_for_read_only(
    make_user, db: Session, configured, trading,
) -> None:
    """Asking for the right to trade is opt-in, per account, by the user."""
    user = make_user(email="st-read-default@test.com")
    api = _linked_api()
    st.connection_portal_url(db, user.id, client=api)
    kwargs = api.authentication.login_snap_trade_user.call_args.kwargs
    assert "connection_type" not in kwargs and "reconnect" not in kwargs


def test_turning_on_trading_reauthorises_the_same_connection(
    make_user, db: Session, configured, trading,
) -> None:
    user = make_user(email="st-upgrade@test.com")
    api = _linked_api()
    st.connection_portal_url(db, user.id, trading_account_id="acct-1", client=api)
    kwargs = api.authentication.login_snap_trade_user.call_args.kwargs
    assert kwargs["connection_type"] == "trade"
    # The SAME connection, not a new one: a new one would give the user a
    # second copy of every account.
    assert kwargs["reconnect"] == "conn-schwab"


def test_the_connection_id_is_read_from_either_shape_the_api_sends(
    make_user, db: Session, configured, trading,
) -> None:
    user = make_user(email="st-upgrade-shape@test.com")
    api = _linked_api()
    st.connection_portal_url(db, user.id, trading_account_id="acct-2", client=api)
    assert api.authentication.login_snap_trade_user.call_args.kwargs["reconnect"] == "conn-fidelity"


def test_trading_cannot_be_turned_on_for_an_account_that_is_not_yours(
    make_user, db: Session, configured, trading,
) -> None:
    user = make_user(email="st-upgrade-foreign@test.com")
    api = _linked_api()
    with pytest.raises(ValueError, match="isn't one of your linked accounts"):
        st.connection_portal_url(db, user.id, trading_account_id="someone-elses", client=api)
    api.authentication.login_snap_trade_user.assert_not_called()


def test_trading_cannot_be_turned_on_while_order_placement_is_off(
    make_user, db: Session, configured,
) -> None:
    user = make_user(email="st-upgrade-off@test.com")
    api = _linked_api()
    with pytest.raises(st.TradingDisabled):
        st.connection_portal_url(db, user.id, trading_account_id="acct-1", client=api)
    api.authentication.login_snap_trade_user.assert_not_called()


@pytest.mark.parametrize("body", [_READ_ONLY, json.dumps(_READ_ONLY), json.dumps(_READ_ONLY).encode()])
def test_a_read_only_refusal_is_recognised_however_the_body_arrives(body) -> None:
    exc = _SdkRefusal(403, body)
    assert st.is_trading_not_permitted(exc) is True
    assert st.broker_reason(exc).startswith("Trading permissions have not been enabled")


def test_other_failures_are_not_mistaken_for_a_read_only_link() -> None:
    assert st.is_trading_not_permitted(RuntimeError("boom")) is False
    assert st.is_trading_not_permitted(_SdkRefusal(400, {"detail": "Insufficient buying power", "code": "1119"})) is False
    assert st.broker_reason(RuntimeError("boom")) is None
    assert st.broker_reason(_SdkRefusal(500, "<html>gateway</html>")) is None


def _preview_error(make_user, db, api, email: str):
    from fastapi import HTTPException

    from app.api.routes.snaptrade import PreviewOrderRequest, preview_order

    user = make_user(email=email)
    st.register_user(db, user.id, client=api)
    with patch.object(st, "_client", return_value=api):
        with pytest.raises(HTTPException) as caught:
            preview_order(
                payload=PreviewOrderRequest(
                    account_id="acct-1", symbol="NVDA", action="BUY", notional=1000.0,
                ),
                current_user=user, db=db,
            )
    return caught.value


def test_REGRESSION_a_read_only_link_is_named_not_reported_as_silence(
    make_user, db: Session, configured, trading,
) -> None:
    from app.api.routes.snaptrade import READ_ONLY_LINK

    api = _linked_api()
    api.trading.get_order_impact.side_effect = _SdkRefusal(403, _READ_ONLY)
    error = _preview_error(make_user, db, api, "st-readonly-409@test.com")
    # 409, not 502: the app offers to turn trading on when it sees this.
    assert error.status_code == 409
    assert error.detail == READ_ONLY_LINK


def test_REGRESSION_a_brokers_refusal_reaches_the_user_as_its_own_sentence(
    make_user, db: Session, configured, trading,
) -> None:
    api = _linked_api()
    api.trading.get_order_impact.side_effect = _SdkRefusal(
        400, {"detail": "Insufficient buying power for this order.", "code": "1119"},
    )
    error = _preview_error(make_user, db, api, "st-refusal@test.com")
    assert error.status_code == 502
    assert error.detail == "Insufficient buying power for this order."
    # Never the exception's own text: that is headers and a body dump.
    assert "HTTP response" not in error.detail and "Reason:" not in error.detail


def test_a_failure_with_no_sentence_gets_one_that_does_not_blame_the_broker_for_silence(
    make_user, db: Session, configured, trading,
) -> None:
    api = _linked_api()
    api.trading.get_order_impact.side_effect = _SdkRefusal(500, None)
    error = _preview_error(make_user, db, api, "st-nosentence@test.com")
    assert (error.status_code, error.detail) == (502, "Couldn't price this order with your brokerage.")


def test_our_own_reason_for_refusing_is_still_shown(
    make_user, db: Session, configured, trading,
) -> None:
    api = _linked_api()
    api.reference_data.symbol_search_user_account.return_value = []
    error = _preview_error(make_user, db, api, "st-untradable@test.com")
    assert (error.status_code, error.detail) == (502, "NVDA is not tradable in this account.")


def _broker(api: MagicMock, name: str, allows) -> MagicMock:
    api.connections.detail_brokerage_authorization.return_value = {
        "id": "conn-schwab", "type": "read",
        "brokerage": {"display_name": name, "allows_trading": allows},
    }
    return api


def test_a_broker_that_does_not_trade_here_is_said_plainly_with_no_dead_end(
    make_user, db: Session, configured, trading,
) -> None:
    """Schwab on a commercial key is read-only until Schwab approves the app.
    Offering "turn on trading" there sends the user to a login for nothing."""
    api = _broker(_linked_api(), "Schwab", False)
    api.trading.get_order_impact.side_effect = _SdkRefusal(403, _READ_ONLY)
    error = _preview_error(make_user, db, api, "st-unsupported@test.com")
    assert error.status_code == 400
    assert error.detail == (
        "Schwab doesn't take orders from Livermore. "
        "Plan the order here, then enter it at Schwab."
    )


def test_a_broker_that_does_trade_here_gets_the_offer_to_turn_it_on(
    make_user, db: Session, configured, trading,
) -> None:
    api = _broker(_linked_api(), "Webull", True)
    api.trading.get_order_impact.side_effect = _SdkRefusal(403, _READ_ONLY)
    assert _preview_error(make_user, db, api, "st-supported@test.com").status_code == 409


def test_a_failed_lookup_does_not_hide_the_read_only_answer(
    make_user, db: Session, configured, trading,
) -> None:
    api = _linked_api()
    api.connections.detail_brokerage_authorization.side_effect = RuntimeError("down")
    api.trading.get_order_impact.side_effect = _SdkRefusal(403, _READ_ONLY)
    assert _preview_error(make_user, db, api, "st-lookup-down@test.com").status_code == 409


def test_no_trading_link_is_made_for_a_broker_that_does_not_trade_here(
    make_user, db: Session, configured, trading,
) -> None:
    user = make_user(email="st-upgrade-unsupported@test.com")
    api = _broker(_linked_api(), "Schwab", False)
    with pytest.raises(ValueError, match="Schwab doesn't take orders from Livermore"):
        st.connection_portal_url(db, user.id, trading_account_id="acct-1", client=api)
    api.authentication.login_snap_trade_user.assert_not_called()


# ── an order the user entered at their own broker, read back ────────────────
#
# Brokers such as Schwab and Robinhood take no orders from Livermore, so an
# option plan is typed in at the broker by hand. Reading the account's orders
# is the only way the app can then say "it is in".


_NVDA_CALL = "NVDA270115C00125000"


def _option_row(order_id: str, *, ticker: str = "NVDA  270115C00125000", **over) -> dict:
    row = {
        "brokerage_order_id": order_id, "status": "ACCEPTED", "action": "BUY_OPEN",
        "universal_symbol": None,
        "option_symbol": {"ticker": ticker, "option_type": "CALL", "strike_price": 125},
        "total_quantity": "1", "filled_quantity": "0", "limit_price": "9.50",
        "order_type": "Limit", "time_in_force": "Day",
        "time_placed": "2026-11-23T20:31:00Z",
    }
    row.update(over)
    return row


def _orders_api(*, recent=None, daily=None) -> MagicMock:
    api = _api()
    info = api.account_information
    info.get_user_account_recent_orders.return_value = {"orders": recent or []}
    info.get_user_account_orders.return_value = daily or []
    return api


def test_an_order_typed_in_at_the_broker_is_found_by_its_contract(
    make_user, db: Session, configured,
) -> None:
    user = make_user(email="opt-found@test.com")
    api = _orders_api(recent=[
        {"brokerage_order_id": "s1", "status": "EXECUTED", "universal_symbol": {"symbol": "NVDA"},
         "option_symbol": None, "total_quantity": "5"},
        _option_row("o1"),
        _option_row("o2", ticker="NVDA  270115P00125000"),
    ])
    st.register_user(db, user.id, client=api)

    orders, live = st.find_option_orders(db, user.id, _NVDA_CALL, client=api)

    assert live is True
    assert [o.order_id for o in orders] == ["o1"]
    order = orders[0]
    assert (order.state, order.status, order.action) == ("working", "ACCEPTED", "BUY_OPEN")
    assert (order.quantity, order.filled_quantity, order.limit_price) == (1.0, 0.0, 9.5)
    assert order.account_id == "acct-1"
    # Pending orders are the point, and they are not in the default answer.
    kwargs = api.account_information.get_user_account_recent_orders.call_args.kwargs
    assert kwargs["only_executed"] is False


def test_the_padded_and_the_plain_contract_symbol_are_the_same_contract() -> None:
    assert st.option_contract_key("NVDA  270115C00125000") == _NVDA_CALL
    assert st.option_contract_key(" nvda270115c00125000 ") == _NVDA_CALL
    assert st.option_contract_key(None) == ""


def test_an_order_in_both_lists_is_reported_once_from_the_live_one(
    make_user, db: Session, configured,
) -> None:
    user = make_user(email="opt-dedupe@test.com")
    api = _orders_api(
        recent=[_option_row("o1", status="EXECUTED", filled_quantity="1")],
        daily=[_option_row("o1"), _option_row("o0", status="CANCELED", time_placed="2026-11-20T15:00:00Z")],
    )
    st.register_user(db, user.id, client=api)

    orders, _ = st.find_option_orders(db, user.id, _NVDA_CALL, client=api)

    assert [(o.order_id, o.state) for o in orders] == [("o1", "filled"), ("o0", "ended")]


def test_a_failed_live_read_falls_back_to_the_daily_list_and_says_so(
    make_user, db: Session, configured,
) -> None:
    user = make_user(email="opt-daily@test.com")
    api = _orders_api(daily=[_option_row("o1")])
    api.account_information.get_user_account_recent_orders.side_effect = RuntimeError("403")
    st.register_user(db, user.id, client=api)

    orders, live = st.find_option_orders(db, user.id, _NVDA_CALL, client=api)

    assert live is False
    assert [o.order_id for o in orders] == ["o1"]


def test_REGRESSION_orders_that_could_not_be_read_are_not_reported_as_no_order(
    make_user, db: Session, configured,
) -> None:
    """Same rule as `SnapTradeReadFailed` everywhere else: "we could not
    look" must never come back as an empty list, which the ticket would
    print as "no order at your broker yet"."""
    user = make_user(email="opt-unread@test.com")
    api = _orders_api()
    api.account_information.get_user_account_recent_orders.side_effect = RuntimeError("down")
    api.account_information.get_user_account_orders.side_effect = RuntimeError("down")
    st.register_user(db, user.id, client=api)

    with pytest.raises(st.SnapTradeReadFailed):
        st.find_option_orders(db, user.id, _NVDA_CALL, client=api)


def test_a_status_this_code_does_not_know_is_passed_on_not_guessed(
    make_user, db: Session, configured,
) -> None:
    user = make_user(email="opt-unknown@test.com")
    api = _orders_api(recent=[_option_row("o1", status="SOMETHING_NEW")])
    st.register_user(db, user.id, client=api)

    orders, _ = st.find_option_orders(db, user.id, _NVDA_CALL, client=api)

    assert (orders[0].state, orders[0].status) == ("unknown", "SOMETHING_NEW")


def test_the_route_answers_for_the_contract_and_never_exposes_the_order_id(
    make_user, db: Session, configured,
) -> None:
    from app.api.routes.snaptrade import snaptrade_option_orders

    user = make_user(email="opt-route@test.com")
    api = _orders_api(recent=[_option_row("o1")])
    st.register_user(db, user.id, client=api)

    with patch.object(st, "_client", return_value=api):
        found = snaptrade_option_orders(contract="NVDA  270115C00125000", current_user=user, db=db)

    assert found.contract == _NVDA_CALL and found.live is True
    assert found.orders[0].state == "working"
    assert "order_id" not in found.orders[0].model_dump()


def test_the_route_says_it_could_not_read_rather_than_answering_empty(
    make_user, db: Session, configured,
) -> None:
    from fastapi import HTTPException

    from app.api.routes.snaptrade import snaptrade_option_orders

    user = make_user(email="opt-route-502@test.com")
    api = _orders_api()
    api.account_information.get_user_account_recent_orders.side_effect = RuntimeError("down")
    api.account_information.get_user_account_orders.side_effect = RuntimeError("down")
    st.register_user(db, user.id, client=api)

    with patch.object(st, "_client", return_value=api):
        with pytest.raises(HTTPException) as caught:
            snaptrade_option_orders(contract=_NVDA_CALL, current_user=user, db=db)
        with pytest.raises(HTTPException) as blank:
            snaptrade_option_orders(contract="  ", current_user=user, db=db)

    assert caught.value.status_code == 502
    assert caught.value.detail == "Couldn't read your orders from your brokerage."
    assert blank.value.status_code == 400


def test_bodies_built_by_the_sdks_own_schemas_are_read(
    make_user, db: Session, configured,
) -> None:
    """The mocks above are plain dicts. These bodies are built by the SDK's
    own model classes, whose values are Decimal and str subclasses, so the
    read is checked against what the SDK hands back, not our idea of it."""
    from snaptrade_client.model.account_value_history_response import AccountValueHistoryResponse
    from snaptrade_client.model.rate_of_return_response import RateOfReturnResponse

    user = make_user(email="acct-sdk@test.com")
    api = _account_api()
    api.account_information.get_account_balance_history.return_value = AccountValueHistoryResponse(
        history=[{"date": "2026-08-01", "total_value": "41200.00"}], currency="USD")
    api.account_information.get_user_account_return_rates.return_value = RateOfReturnResponse(
        data=[{"timeframe": "1Y", "return_percent": 5.97, "created_date": "2026-08-02T04:00:00Z"}])
    st.register_user(db, user.id, client=api)
    assert st.get_balance_history(db, user.id, client=api) == [
        {"account_id": "acct-1", "date": "2026-08-01", "total_value": 41200.0, "currency": "USD"}]
    assert st.get_return_rates(db, user.id, client=api) == [
        {"account_id": "acct-1", "timeframe": "1Y", "return_percent": 5.97,
         "created_date": "2026-08-02T04:00:00Z"}]


def test_each_read_logs_its_row_count_and_a_missing_key_by_name(
    make_user, db: Session, configured, caplog,
) -> None:
    """Trap 14, item 4: unverified against a real account, so each read logs
    how many rows it got (counts only), and a body without the expected key
    logs its key names at WARNING."""
    import logging

    user = make_user(email="acct-log@test.com")
    api = _account_api()
    st.register_user(db, user.id, client=api)
    with caplog.at_level(logging.INFO, logger=st._log.name):
        st.get_balance_history(db, user.id, client=api)
        st.get_return_rates(db, user.id, client=api)
    infos = [r.getMessage() for r in caplog.records if r.levelno == logging.INFO]
    assert "snaptrade: balance_history account=acct-1 rows=2" in infos
    assert "snaptrade: return_rates account=acct-1 rows=2" in infos
    assert not [r for r in caplog.records if r.levelno >= logging.WARNING]
    # No values in the log.
    assert not any("41200" in m or "18.4" in m for m in infos)

    caplog.clear()
    api.account_information.get_account_balance_history.return_value = {"data": [], "total": 0}
    with caplog.at_level(logging.INFO, logger=st._log.name):
        assert st.get_balance_history(db, user.id, client=api) == []
    warnings = [r.getMessage() for r in caplog.records if r.levelno == logging.WARNING]
    assert warnings == ["snaptrade: balance_history account=acct-1 no 'history' in body; keys=['data', 'total']"]


def test_non_finite_figures_are_none_so_the_routes_can_answer(
    make_user, db: Session, configured,
) -> None:
    """"NaN" and "inf" parse as floats but JSON cannot carry them, so the
    route would 500. Both readers treat them as unreadable: None."""
    user = make_user(email="acct-nan@test.com")
    api = _account_api()
    api.account_information.get_account_balance_history.return_value = {
        "history": [{"date": "2026-08-01", "total_value": "NaN"},
                    {"date": "2026-08-02", "total_value": "inf"}], "currency": "USD"}
    api.account_information.get_user_account_return_rates.return_value = {
        "data": [{"timeframe": "1Y", "return_percent": float("nan")},
                 {"timeframe": "ALL", "return_percent": "-Infinity"}]}
    st.register_user(db, user.id, client=api)
    assert [r["total_value"] for r in st.get_balance_history(db, user.id, client=api)] == [None, None]
    assert [r["return_percent"] for r in st.get_return_rates(db, user.id, client=api)] == [None, None]


def test_an_empty_body_is_the_broker_reporting_none_not_a_new_shape(
    make_user, db: Session, configured, caplog,
) -> None:
    import logging

    user = make_user(email="acct-empty@test.com")
    api = _account_api()
    api.account_information.get_account_balance_history.return_value = {}
    st.register_user(db, user.id, client=api)
    with caplog.at_level(logging.INFO, logger=st._log.name):
        assert st.get_balance_history(db, user.id, client=api) == []
    assert not [r for r in caplog.records if r.levelno >= logging.WARNING]
