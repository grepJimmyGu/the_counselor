"""The routes over the hour's whole history (revamp Slice H, H1a).

Through `/api/snaptrade/behavior` and `/api/mirror/timing` with the SnapTrade
client mocked: the range never reaches the broker, one read serves every
range for an hour, one failed account is named, options stay out of timing,
and the shape log line carries no symbols, amounts or account ids.
"""

from __future__ import annotations

import logging
from unittest.mock import MagicMock, patch

import pytest
from cryptography.fernet import Fernet
from fastapi import HTTPException
from sqlalchemy.orm import Session

from app.services import snaptrade_service as st
from app.services import trade_history_store


@pytest.fixture(autouse=True)
def _fresh_store():
    trade_history_store.clear()
    from app.api.routes import mirror as mirror_routes
    mirror_routes._cache_clear()
    yield
    trade_history_store.clear()
    mirror_routes._cache_clear()


@pytest.fixture
def configured(monkeypatch):
    key = Fernet.generate_key().decode()
    s = st.get_settings()
    monkeypatch.setattr(s, "snaptrade_client_id", "cid", raising=False)
    monkeypatch.setattr(s, "snaptrade_consumer_key", "ckey", raising=False)
    monkeypatch.setattr(s, "snaptrade_encryption_key", key, raising=False)
    return key


def _api(rows, accounts=None) -> MagicMock:
    api = MagicMock()
    api.authentication.register_snap_trade_user.return_value = {
        "userId": "u1", "userSecret": "SECRET-VALUE",
    }
    api.account_information.list_user_accounts.return_value = accounts or [
        {"id": "acct-1", "name": "Individual", "institution_name": "Schwab"},
    ]
    api.account_information.get_account_activities.return_value = {"data": rows}
    api.account_information.get_all_account_positions.return_value = []
    return api


def _stock(id_, kind, sym, units, price, day):
    return {"id": id_, "type": kind, "symbol": {"symbol": {"symbol": sym}},
            "units": units, "price": price, "trade_date": day}


def _option(id_, kind, units, price, day, *, action=None, symbol=None):
    return {
        "id": id_, "type": kind, "symbol": symbol,
        "option_symbol": {
            "id": "o1", "ticker": "AAPL  260116C00200000", "option_type": "CALL",
            "strike_price": 200, "expiration_date": "2026-01-16",
            "underlying_symbol": {"symbol": "AAPL"}, "is_mini_option": False,
        },
        "option_type": action, "units": units, "price": price, "trade_date": day,
    }


def _behavior(user, db, **kw):
    from app.api.routes.snaptrade import snaptrade_behavior
    return snaptrade_behavior(current_user=user, db=db, **kw)


def test_the_range_is_never_sent_to_the_broker_and_older_buys_match(
    make_user, db: Session, configured,
):
    """REGRESSION, Slice H. Jimmy's first view was 1M. The range went to the
    broker, so a sale in it of shares bought before it had nothing to match
    and was left out of profit, win rate and holding time."""
    user = make_user(email="h1a-range@test.com")
    api = _api([
        _stock("1", "BUY", "NVDA", 10, 100.0, "2025-06-02"),
        _stock("2", "SELL", "NVDA", 10, 130.0, "2026-11-20"),
    ])
    st.register_user(db, user.id, client=api)
    with patch.object(st, "_client", return_value=api):
        out = _behavior(user, db, start_date="2026-11-11", end_date="2026-12-11")

    kwargs = api.account_information.get_account_activities.call_args.kwargs
    assert "start_date" not in kwargs and "end_date" not in kwargs
    assert out.round_trips == 1
    assert out.realised_pnl == 300.0
    assert out.unmatched_sells == 0
    cov = out.coverage
    assert cov.trades_read == 1 and cov.counted == 1 and cov.left_out == 0
    assert cov.history_start == "2025-06-02"
    assert cov.range_start == "2026-11-11" and cov.fetched_at


def test_switching_range_within_the_hour_asks_the_broker_nothing(
    make_user, db: Session, configured,
):
    user = make_user(email="h1a-once@test.com")
    api = _api([
        _stock("1", "BUY", "NVDA", 10, 100.0, "2025-06-02"),
        _stock("2", "SELL", "NVDA", 10, 130.0, "2026-11-20"),
    ])
    st.register_user(db, user.id, client=api)
    with patch.object(st, "_client", return_value=api):
        _behavior(user, db, start_date="2026-11-11")
        _behavior(user, db, start_date="2026-06-11")
        _behavior(user, db, start_date="2025-12-11")
    assert api.account_information.get_account_activities.call_count == 1


def test_one_account_failing_is_named_not_hidden(make_user, db: Session, configured):
    user = make_user(email="h1a-fail@test.com")
    api = _api([], accounts=[
        {"id": "acct-1", "name": "Individual", "institution_name": "Schwab"},
        {"id": "acct-2", "name": "Roth IRA", "institution_name": "Robinhood"},
    ])

    def activities(**kw):
        if kw["account_id"] == "acct-2":
            raise RuntimeError("403 from the broker")
        return {"data": [_stock("1", "BUY", "NVDA", 1, 100.0, "2026-01-02")]}

    api.account_information.get_account_activities.side_effect = activities
    st.register_user(db, user.id, client=api)
    with patch.object(st, "_client", return_value=api):
        out = _behavior(user, db)
    assert out.coverage.accounts_read == 1
    assert [(u.account_id, u.name, u.institution_name) for u in out.coverage.accounts_unread] == [
        ("acct-2", "Roth IRA", "Robinhood"),
    ]


def test_every_account_failing_is_a_502_never_an_empty_record(
    make_user, db: Session, configured,
):
    user = make_user(email="h1a-allfail@test.com")
    api = _api([])
    api.account_information.get_account_activities.side_effect = RuntimeError("down")
    st.register_user(db, user.id, client=api)
    with patch.object(st, "_client", return_value=api), pytest.raises(HTTPException) as err:
        _behavior(user, db)
    assert err.value.status_code == 502
    assert trade_history_store.peek(user.id) is None      # a failure is never stored


def test_a_malformed_range_is_a_400(make_user, db: Session, configured):
    user = make_user(email="h1a-400@test.com")
    with pytest.raises(HTTPException) as err:
        _behavior(user, db, start_date="last month")
    assert err.value.status_code == 400


@pytest.mark.parametrize("symbol", [None, {"symbol": "AAPL"}])
def test_an_option_reaches_the_record_as_its_own_instrument(
    make_user, db: Session, configured, symbol,
):
    user = make_user(email=f"h1a-opt-{bool(symbol)}@test.com")
    api = _api([
        _stock("s1", "BUY", "AAPL", 100, 190.0, "2026-01-02"),
        _option("o1", "BUY", 2, 3.0, "2026-01-05", action="BUY_TO_OPEN", symbol=symbol),
        _option("o2", "SELL", 2, 4.5, "2026-01-09", action="SELL_TO_CLOSE", symbol=symbol),
    ])
    st.register_user(db, user.id, client=api)
    with patch.object(st, "_client", return_value=api):
        out = _behavior(user, db)
    assert out.round_trips == 1
    assert out.realised_pnl == pytest.approx(300.0)
    assert out.coverage.option_rows == 2
    assert out.coverage.still_open == 1          # the shares, untouched
    assert out.exit_gap.sells_total == 0          # an option sale is not priced as shares


def test_the_shape_line_has_counts_and_dates_only(
    make_user, db: Session, configured, caplog,
):
    user = make_user(email="h1a-log@test.com")
    api = _api([
        _stock("1", "BUY", "NVDA", 10, 123.45, "2026-01-02"),
        _option("2", "SELL", 1, 4.5, "2026-01-09", action="SELL_TO_OPEN",
                symbol={"symbol": "AAPL"}),
        {"id": "3", "type": "OPTIONEXPIRATION", "symbol": None,
         "option_symbol": {"ticker": "AAPL  260116C00200000"},
         "trade_date": "2026-01-16"},
    ])
    st.register_user(db, user.id, client=api)
    with caplog.at_level(logging.INFO, logger="livermore.snaptrade"), \
            patch.object(st, "_client", return_value=api):
        _behavior(user, db)
    lines = [r.getMessage() for r in caplog.records if "activity_shape" in r.getMessage()]
    assert len(lines) == 1
    line = lines[0]
    assert "rows=3" in line and "option_symbol=2" in line and "both=1" in line
    assert "'OPTIONEXPIRATION': 1" in line and "'SELL_TO_OPEN': 1" in line
    assert "first=2026-01-02" in line and "last=2026-01-16" in line
    assert "option_type_no_contract=0" in line and "option_no_marker=0" in line
    assert "option_events_with={'units': 0, 'price': 0, 'option_symbol': 1}" in line
    for secret in ("NVDA", "AAPL", "123.45", "acct-1", "260116"):
        assert secret not in line


def test_timing_reads_the_same_hour_and_leaves_options_out_counted(
    make_user, db: Session, configured,
):
    from app.api.routes.mirror import mirror_timing

    user = make_user(email="h1a-timing@test.com")
    api = _api([
        _stock("s1", "BUY", "NVDA", 10, 100.0, "2026-01-02"),
        _option("o1", "BUY", 1, 3.0, "2026-01-05", action="BUY_TO_OPEN"),
    ])
    st.register_user(db, user.id, client=api)
    with patch.object(st, "_client", return_value=api):
        _behavior(user, db)
        view = mirror_timing(current_user=user, db=db)
    assert api.account_information.get_account_activities.call_count == 1
    assert view.coverage.options_left_out == 1


def test_linking_a_broker_drops_the_hour(make_user, db: Session, configured):
    from app.api.routes.snaptrade import _drop_history_if_accounts_changed

    user = make_user(email="h1a-drop@test.com")
    api = _api([_stock("1", "BUY", "NVDA", 1, 100.0, "2026-01-02")])
    st.register_user(db, user.id, client=api)
    with patch.object(st, "_client", return_value=api):
        _behavior(user, db)
    assert trade_history_store.peek(user.id) is not None
    _drop_history_if_accounts_changed(user.id, 1)          # same count: kept
    assert trade_history_store.peek(user.id) is not None
    _drop_history_if_accounts_changed(user.id, 2)          # a new account: dropped
    assert trade_history_store.peek(user.id) is None


def test_the_hour_expires(make_user, db: Session, configured, monkeypatch):
    user = make_user(email="h1a-ttl@test.com")
    api = _api([_stock("1", "BUY", "NVDA", 1, 100.0, "2026-01-02")])
    st.register_user(db, user.id, client=api)
    clock = [1_000_000.0]
    monkeypatch.setattr(trade_history_store, "_now", lambda: clock[0])
    with patch.object(st, "_client", return_value=api):
        _behavior(user, db)
        clock[0] += trade_history_store.TTL_SECONDS + 1
        _behavior(user, db)
    assert api.account_information.get_account_activities.call_count == 2
