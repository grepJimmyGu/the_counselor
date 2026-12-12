"""SnapTrade — brokerage connection (slice 3) and order placement (4c).

Registers a Livermore user with SnapTrade, hands them a portal to connect a
broker, reads back the holdings their broker reports, and — when trading is
enabled for the environment — prices and places an order the user has
confirmed.

WHAT IS STILL ENFORCED. Order placement is a deliberate product decision,
but two things about it are not negotiable and the guard test fails the
build on either: no order may be sent without a preview the user saw
(SnapTrade's force-order path is banned outright), and no order may
originate anywhere but a request a person made (nothing in `jobs/`, ever).
See `tests/test_snaptrade_readonly_guard.py`.

WHY THE OFFICIAL SDK. Every request is signed with a timestamp + HMAC
scheme. Hand-rolling that is precisely the class of thing that fails
subtly and silently, which is what trap #14 in apps/api/CLAUDE.md is about.
The SDK is the vendor's own description of their surface.

CONFIGURATION IS ALL-OR-NOTHING. Without all three env vars the feature
reports itself unconfigured and its routes 503. It never degrades to
storing a brokerage credential in the clear, and it never crashes the app
at boot — a missing key must not take production down (trap #11).
"""

from __future__ import annotations

import json
import logging
import math
from dataclasses import dataclass
from datetime import datetime, timezone
from typing import Any, Dict, List, Optional, Tuple
from uuid import uuid4

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.core.config import get_settings
from app.models.snaptrade_user import SnapTradeUser

_log = logging.getLogger("livermore.snaptrade")


class SnapTradeReadFailed(RuntimeError):
    """Every connected account's read failed — so we know nothing, rather than
    knowing the account is empty.

    ⚠ The distinction this exists to preserve: `[]` must mean *we looked and
    there is nothing there*. When it can also mean *we could not look*, every
    figure downstream becomes unfalsifiable — and the surface says so out loud.

    Found 2026-09-07. SnapTrade returned `401 Invalid timestamp`; the
    per-account handler logged it and moved on; the list stayed empty; the
    route computed `round_trips == 0`; and the Mirror told the user

        "No trades in this window."

    A transient auth failure rendered as a confident claim about their own
    account. Same shape as #354, where a parse bug made every user's holdings
    look empty and the test account's true answer was also empty, so nobody
    saw it for weeks.

    Partial failure is deliberately NOT this: someone with three brokers
    connected should not lose all three because one is having a bad morning.
    That case returns what it has and logs the rest.
    """


class SnapTradeNotConfigured(RuntimeError):
    """Raised when the env vars are absent. Callers turn this into a 503 —
    it is an operator state, not a user error."""


@dataclass(frozen=True)
class BrokerPosition:
    """One holding, in the only terms this product needs.

    `average_purchase_price` is the broker's cost basis, and it is the
    reason this integration is worth building: `declare_position` needs
    symbol + shares + entry price, and the broker supplies all three. The
    manual entry that gated the whole execution loop disappears rather than
    merely getting easier.
    """

    account_id: str
    symbol: str
    units: float
    average_purchase_price: Optional[float]
    last_price: Optional[float]
    open_pnl: Optional[float]
    # The broker's own classification. A money-market fund is where cash
    # sits, not a position someone sized — and SnapTrade says so directly,
    # which beats any ticker list we could maintain. Surfaced rather than
    # filtered: the holdings table SHOULD show a sweep balance, while every
    # behavioural analytic must exclude it (PRD-43a §3.8.4).
    cash_equivalent: bool = False
    # What the broker says the instrument is: `instrument.kind` on the live
    # shape, passed through as sent (lower-cased). SnapTrade SDK 13.0.3 types
    # it as stock | option | crypto | future | etf | mutualfund | cef | adr |
    # cfd | other; the capture of 2026-08-27 in the tests carried "equity" for
    # a stock, so no mapping is applied here. None on the older flat
    # shape (revamp H3: counting share holdings).
    kind: Optional[str] = None
    # When the broker's positions were fetched from the brokerage:
    # `data_freshness.as_of` on the envelope, repeated on each row of that
    # account. None when absent (the bare-list shape).
    as_of: Optional[str] = None


def is_configured() -> bool:
    s = get_settings()
    return bool(
        s.snaptrade_client_id
        and s.snaptrade_consumer_key
        and s.snaptrade_encryption_key
    )


# ── secret handling ─────────────────────────────────────────────────────────


def _fernet():
    from cryptography.fernet import Fernet

    s = get_settings()
    if not s.snaptrade_encryption_key:
        raise SnapTradeNotConfigured("snaptrade_encryption_key is not set")
    return Fernet(s.snaptrade_encryption_key.encode())


def encrypt_secret(plaintext: str) -> str:
    return _fernet().encrypt(plaintext.encode()).decode()


def decrypt_secret(token: str) -> str:
    return _fernet().decrypt(token.encode()).decode()


# ── client ──────────────────────────────────────────────────────────────────


def _client():
    """The SDK client. Imported lazily so the app boots without the package
    present and without the env vars set — the feature simply reports itself
    unconfigured."""
    if not is_configured():
        raise SnapTradeNotConfigured("SnapTrade env vars are not set")
    from snaptrade_client import SnapTrade, SnapTradeAuth

    s = get_settings()
    # Credentials go through `auth`, NOT as top-level kwargs. The
    # constructor still ACCEPTS `client_id=` / `consumer_key=` — and raises
    # TypeError("... must be passed through 'auth'") if either is non-None.
    # So the natural-looking call compiles, passes any test that injects a
    # client, and blows up the first time a real user clicks Connect.
    # Verified against the SDK's own constructor, not recalled.
    factory = (
        SnapTradeAuth.personal_api_key
        if s.snaptrade_auth_mode.strip().lower() == "personal"
        else SnapTradeAuth.commercial_api_key
    )
    return SnapTrade(auth=factory(
        consumer_key=s.snaptrade_consumer_key,
        client_id=s.snaptrade_client_id,
    ))


# ── registration + connection ───────────────────────────────────────────────


def get_registration(db: Session, user_id: str) -> Optional[SnapTradeUser]:
    return db.execute(
        select(SnapTradeUser).where(SnapTradeUser.user_id == user_id)
    ).scalar_one_or_none()


def register_user(db: Session, user_id: str, *, client: Any = None) -> SnapTradeUser:
    """Register this Livermore user with SnapTrade, or return the existing
    registration. Idempotent — re-registering would issue a NEW userSecret
    and orphan every connection the user already authorised.
    """
    existing = get_registration(db, user_id)
    if existing is not None:
        return existing

    api = client or _client()
    resp = api.authentication.register_snap_trade_user(user_id=user_id)
    body = _body(resp)
    secret = body.get("userSecret")
    st_user_id = body.get("userId") or user_id
    if not secret:
        raise RuntimeError("SnapTrade registration returned no userSecret")

    row = SnapTradeUser(
        id=str(uuid4()),
        user_id=user_id,
        snaptrade_user_id=str(st_user_id),
        user_secret_encrypted=encrypt_secret(str(secret)),
    )
    db.add(row)
    db.commit()
    db.refresh(row)
    return row


def return_url_for(path: Optional[str]) -> str:
    """Build the post-authorisation return URL from a caller-supplied PATH.

    OPEN-REDIRECT GUARD. `custom_redirect` tells SnapTrade where to send the
    user after they finish at their broker — so whatever reaches it is a
    destination we hand a real person mid-flow, having just asked them to
    trust us with a brokerage login. If a client could pass a full URL, that
    is an open redirect on the most sensitive step in the product.

    So the client sends a path and NEVER a URL. The origin comes from our own
    configuration, and anything that is not a simple site-relative path is
    discarded rather than sanitised — "//evil.com" and "https://evil.com" are
    both just not paths, and half-cleaning a hostile input is how these bugs
    survive review.
    """
    import os

    site = os.environ.get(
        "NEXT_PUBLIC_SITE_URL", "https://livermorealpha.com"
    ).rstrip("/")
    if not path or not path.startswith("/") or path.startswith("//"):
        return site
    if "\\" in path or "\n" in path or "\r" in path:
        return site
    return site + path


def connection_portal_url(
    db: Session,
    user_id: str,
    *,
    return_path: Optional[str] = None,
    trading_account_id: Optional[str] = None,
    client: Any = None,
) -> str:
    """A one-time URL where the user authorises their own broker.

    With `trading_account_id`, the URL re-authorises the connection that
    account belongs to, this time asking the broker for permission to place
    orders. Without it the connection is read-only, as it always was.

    The authorisation happens on SnapTrade's portal against the broker's own
    login — Livermore never sees the user's brokerage credentials, which is
    the entire point of doing this through an aggregator.

    `return_path` is where SnapTrade sends them afterwards. Without it they
    land wherever SnapTrade defaults to, which for someone halfway through
    the portfolio flow means losing their place immediately after doing the
    most trust-demanding thing we ask of them.
    """
    reg = get_registration(db, user_id) or register_user(db, user_id, client=client)
    api = client or _client()
    permission: Dict[str, str] = {}
    if trading_account_id:
        # SnapTrade creates every connection READ-ONLY unless asked otherwise
        # (`connectionType` "Defaults to read"). A read-only connection can
        # list holdings and refuses every order with error 3007. Its documented
        # upgrade is to re-authorise the SAME connection with trading asked
        # for: `reconnect=<connection id>` plus `connection_type="trade"`.
        # A new connection instead would duplicate the user's accounts.
        _require_trading()
        connection_id = connection_id_for_account(
            db, user_id, trading_account_id, client=api
        )
        if not connection_id:
            raise ValueError("That account isn't one of your linked accounts.")
        allows, broker = trading_support(db, user_id, trading_account_id, client=api)
        if allows is False:
            raise ValueError(trading_unsupported_message(broker))
        permission = {"connection_type": "trade", "reconnect": connection_id}
    resp = api.authentication.login_snap_trade_user(
        user_id=reg.user_id,
        user_secret=decrypt_secret(reg.user_secret_encrypted),
        custom_redirect=return_url_for(return_path),
        **permission,
    )
    body = _body(resp)
    url = body.get("redirectURI") or body.get("redirect_uri")
    if not url:
        raise RuntimeError("SnapTrade login returned no redirect URI")
    return str(url)


def connection_id_for_account(
    db: Session, user_id: str, account_id: str, *, client: Any = None
) -> Optional[str]:
    """The brokerage connection an account of THIS user belongs to.

    Looked up in the user's own account list rather than taken from the
    caller, so nobody can point the re-authorisation at a connection that is
    not theirs.
    """
    for account in list_accounts(db, user_id, client=client):
        if str(account.get("id") or "") != str(account_id):
            continue
        connection = account.get("brokerage_authorization")
        if isinstance(connection, dict):
            connection = connection.get("id")
        return str(connection) if connection else None
    return None


def trading_support(
    db: Session, user_id: str, account_id: str, *, client: Any = None
) -> "tuple[Optional[bool], Optional[str]]":
    """(whether this account's broker takes orders through SnapTrade, its name).

    The first is None when it could not be established. It matters because
    "read-only" has two different meanings to a user: a link that can be
    re-authorised for trading, and a broker that does not offer trading here
    at all. Schwab, Fidelity, Robinhood and Interactive Brokers are read-only
    on a commercial key (SnapTrade's broker access guide, 2026-11-23); Schwab
    trades only after the app itself is approved by Schwab. Offering "turn on
    trading" for those would send someone to their broker's login for nothing.
    """
    reg = get_registration(db, user_id)
    if reg is None:
        return None, None
    api = client or _client()
    connection_id = connection_id_for_account(db, user_id, account_id, client=api)
    if not connection_id:
        return None, None
    resp = api.connections.detail_brokerage_authorization(
        authorization_id=connection_id,
        user_id=reg.user_id,
        user_secret=decrypt_secret(reg.user_secret_encrypted),
    )
    body = _body(resp)
    brokerage = body.get("brokerage") if isinstance(body, dict) else None
    if not isinstance(brokerage, dict):
        return None, None
    name = brokerage.get("display_name") or brokerage.get("name")
    allows = brokerage.get("allows_trading")
    return (
        allows if isinstance(allows, bool) else None,
        str(name) if isinstance(name, str) and name else None,
    )


def trading_unsupported_message(broker: Optional[str]) -> str:
    name = broker or "This broker"
    return (
        f"{name} doesn't take orders from Livermore. "
        f"Plan the order here, then enter it at {broker or 'your broker'}."
    )


# ── what the aggregator said when it refused ───────────────────────────────

# SnapTrade's code for "this connection may read the account but not trade".
_TRADING_NOT_PERMITTED = "3007"


def _refusal(exc: BaseException) -> Dict[str, Any]:
    """The JSON body of an SDK `ApiException`, or {} for anything else."""
    body = getattr(exc, "body", None)
    if isinstance(body, (bytes, bytearray)):
        body = body.decode("utf-8", "replace")
    if isinstance(body, str):
        try:
            body = json.loads(body)
        except ValueError:
            return {}
    return body if isinstance(body, dict) else {}


def is_trading_not_permitted(exc: BaseException) -> bool:
    """True when an order was refused because the connection is read-only."""
    return str(_refusal(exc).get("code") or "") == _TRADING_NOT_PERMITTED


def broker_reason(exc: BaseException) -> Optional[str]:
    """The sentence the broker or aggregator gave for refusing, if it gave one.

    `str(exc)` on an SDK error is the status line, every response header and
    the body. That is right for a log and wrong for a person, and the app
    correctly refuses to show it, which left "your brokerage didn't answer"
    on screen for a brokerage that had answered. This is the one line of it
    written for a reader.
    """
    detail = _refusal(exc).get("detail")
    if not isinstance(detail, str):
        return None
    detail = " ".join(detail.split())
    return detail[:200] if detail else None


# ── reading ─────────────────────────────────────────────────────────────────


def list_accounts(
    db: Session, user_id: str, *, client: Any = None
) -> List[Dict[str, Any]]:
    reg = get_registration(db, user_id)
    if reg is None:
        return []
    api = client or _client()
    resp = api.account_information.list_user_accounts(
        user_id=reg.user_id,
        user_secret=decrypt_secret(reg.user_secret_encrypted),
    )
    return list(_body(resp) or [])


def list_positions(
    db: Session, user_id: str, *, client: Any = None
) -> List[BrokerPosition]:
    """Every holding across every connected account.

    A failure on ONE account is logged and skipped rather than failing the
    whole read: a user with three brokers connected should not lose sight of
    all of them because one is having a bad morning.
    """
    reg = get_registration(db, user_id)
    if reg is None:
        return []
    api = client or _client()
    secret = decrypt_secret(reg.user_secret_encrypted)

    out: List[BrokerPosition] = []
    attempted = failed = 0
    for account in list_accounts(db, user_id, client=api):
        account_id = str(account.get("id") or "")
        if not account_id:
            continue
        attempted += 1
        try:
            # `get_all_account_positions` -> GET /accounts/{accountId}/positions/all.
            # Verified against the SDK's own path module, not recalled:
            # `get_user_account_positions` is the plausible-sounding name
            # and it does not exist. Trap #14 in apps/api/CLAUDE.md.
            resp = api.account_information.get_all_account_positions(
                user_id=reg.user_id, user_secret=secret, account_id=account_id,
            )
            body = _body(resp)
            # ENVELOPE. Production returns `{"results": [...],
            # "data_freshness": {...}}`; some builds return a bare list.
            # Iterating the envelope yields its KEY STRINGS, which is how
            # every position read failed silently — `list_activities` has
            # had this guard since day one and this path never got it.
            rows = body.get("results") if isinstance(body, dict) else body
            freshness = body.get("data_freshness") if isinstance(body, dict) else None
            as_of = _iso(freshness.get("as_of")) if isinstance(freshness, dict) else None
            for pos in rows or []:
                symbol = _symbol_of(pos)
                if not symbol or not isinstance(pos, dict):
                    continue
                out.append(BrokerPosition(
                    account_id=account_id,
                    symbol=symbol,
                    # Numeric fields arrive as STRINGS on the live shape.
                    units=_maybe_float(pos.get("units")) or 0.0,
                    # `cost_basis` is what the live shape calls it; the
                    # older flat shape used `average_purchase_price`.
                    average_purchase_price=_maybe_float(
                        pos.get("average_purchase_price")
                        if pos.get("average_purchase_price") is not None
                        else pos.get("cost_basis")
                    ),
                    last_price=_maybe_float(pos.get("price")),
                    # Absent from the live shape — None, never a fabricated
                    # zero, which would render as "flat" on a real gain.
                    open_pnl=_maybe_float(pos.get("open_pnl")),
                    cash_equivalent=bool(pos.get("cash_equivalent") or False),
                    kind=_instrument_kind(pos),
                    as_of=as_of,
                ))
        except Exception:  # noqa: BLE001
            failed += 1
            _log.exception(
                "snaptrade: positions read failed for account %s", account_id
            )

    if attempted and failed == attempted:
        # Not "you hold nothing" — which is a worse thing to say wrongly.
        raise SnapTradeReadFailed(
            f"all {attempted} account position read(s) failed"
        )

    reg.last_synced_at = datetime.utcnow()
    db.commit()
    return out


# ── the account, as the broker sees it ──────────────────────────────────────
#
# Everything below is a READ. None of it maps a trade onto a Livermore
# strategy — the user's brokerage history is worth seeing on its own terms,
# and forcing it through a strategy lens would hide the trades that don't fit
# one, which is most of them.


@dataclass(frozen=True)
class BrokerActivity:
    """One thing that happened in the account: a buy, a sell, a dividend.

    `trade_date` is when it happened; `settlement_date` is when it cleared.
    They differ by days and only the first is what a person means by "when
    I bought it."
    """

    account_id: str
    activity_id: Optional[str]
    type: Optional[str]          # BUY | SELL | DIVIDEND | FEE | …
    symbol: Optional[str]
    units: Optional[float]
    price: Optional[float]
    amount: Optional[float]
    fee: Optional[float]
    currency: Optional[str]
    trade_date: Optional[str]
    settlement_date: Optional[str]
    description: Optional[str]
    # The option contract, when the row is one (Slice H, R60). From the SDK's
    # UniversalActivity.option_symbol (OptionsSymbol, 13.0.3): `ticker` is the
    # OCC symbol, `option_type` CALL or PUT, plus strike, expiry, the
    # underlying and `is_mini_option`. `option_action` is the ROW's
    # `option_type` — BUY_TO_OPEN / BUY_TO_CLOSE / SELL_TO_OPEN /
    # SELL_TO_CLOSE — renamed so it is never confused with CALL/PUT.
    option_ticker: Optional[str] = None
    option_kind: Optional[str] = None
    strike: Optional[float] = None
    expiry: Optional[str] = None
    underlying: Optional[str] = None
    is_mini_option: Optional[bool] = None
    option_action: Optional[str] = None


def _option_fields(a: Dict[str, Any]) -> Dict[str, Any]:
    """The contract's parts from an activity row; all None for a stock row."""
    opt = a.get("option_symbol")
    action = a.get("option_type")
    out: Dict[str, Any] = {
        "option_action": str(action).strip().upper() if action else None,
    }
    if not isinstance(opt, dict) or not opt.get("ticker"):
        return out
    under = opt.get("underlying_symbol")
    under_sym = None
    if isinstance(under, dict):
        under_sym = under.get("symbol") or under.get("raw_symbol")
    elif isinstance(under, str):
        under_sym = under
    kind = opt.get("option_type")
    out.update({
        "option_ticker": str(opt.get("ticker")),
        "option_kind": str(kind).upper() if kind else None,
        "strike": _maybe_float(opt.get("strike_price")),
        "expiry": _iso(opt.get("expiration_date")),
        "underlying": str(under_sym).strip().upper() if under_sym else None,
        "is_mini_option": bool(opt.get("is_mini_option")) if opt.get("is_mini_option") is not None else None,
    })
    return out


def _each_account(db: Session, user_id: str, client: Any):
    """Yield (api, secret, account_id) for every connected account.

    Shared by every read below so a failure on one broker skips that broker
    rather than the whole page — a user with three connected should not lose
    all three because one is having a bad morning.
    """
    reg = get_registration(db, user_id)
    if reg is None:
        return
    api = client or _client()
    secret = decrypt_secret(reg.user_secret_encrypted)
    for account in list_accounts(db, user_id, client=api):
        account_id = str(account.get("id") or "")
        if account_id:
            yield api, reg.user_id, secret, account_id


# A hard stop on the page loop below. 40 pages at the default 250 is 10,000
# transactions per account — past any retail history, and low enough that a
# broker looping on us costs one slow request rather than an outage. Hitting
# it is logged, never silent.
_MAX_ACTIVITY_PAGES = 40


def _activities_page(
    api: Any, st_user: str, secret: str, account_id: str, *,
    start_date: Optional[str], end_date: Optional[str],
    limit: int, offset: int,
) -> "tuple[List[Dict[str, Any]], Optional[int]]":
    """One page. Returns its rows and the broker's `total` when it gives one.

    The envelope is `PaginatedUniversalActivity` — `{data: [...],
    pagination: {offset, limit, total}}` — but some SDK builds hand back a
    bare list with no pagination block at all, so `total` is optional and
    the caller falls back to the short-page rule.
    """
    kwargs: Dict[str, Any] = {
        "user_id": st_user, "user_secret": secret,
        "account_id": account_id, "limit": limit, "offset": offset,
    }
    if start_date:
        kwargs["start_date"] = start_date
    if end_date:
        kwargs["end_date"] = end_date
    body = _body(api.account_information.get_account_activities(**kwargs)) or {}
    if not isinstance(body, dict):
        return list(body or []), None
    rows = list(body.get("data") or [])
    total = None
    pag = body.get("pagination")
    if isinstance(pag, dict):
        total = _maybe_int(pag.get("total"))
    return rows, total


def _activity_of(a: Dict[str, Any], account_id: str, act_id: Optional[str]) -> BrokerActivity:
    return BrokerActivity(
        account_id=account_id,
        activity_id=act_id,
        type=a.get("type"),
        symbol=_symbol_of(a),
        units=_maybe_float(a.get("units")),
        price=_maybe_float(a.get("price")),
        amount=_maybe_float(a.get("amount")),
        fee=_maybe_float(a.get("fee")),
        currency=(a.get("currency") or {}).get("code")
        if isinstance(a.get("currency"), dict) else a.get("currency"),
        trade_date=_iso(a.get("trade_date")),
        settlement_date=_iso(a.get("settlement_date")),
        description=a.get("description"),
        **_option_fields(a),
    )


def _account_activities(
    api: Any, st_user: str, secret: str, account_id: str, *,
    start_date: Optional[str], end_date: Optional[str], limit: int,
    raw_rows: Optional[List[Dict[str, Any]]] = None,
) -> List[BrokerActivity]:
    """Every page of one account's activities. Raises on a failed read.

    `raw_rows`, when given, collects the broker's rows as sent, for the shape
    log line (never logged themselves).
    """
    out: List[BrokerActivity] = []
    seen: set = set()
    offset = 0
    for _page_no in range(_MAX_ACTIVITY_PAGES):
        rows, total = _activities_page(
            api, st_user, secret, account_id,
            start_date=start_date, end_date=end_date,
            limit=limit, offset=offset,
        )
        for a in rows:
            act_id = str(a.get("id")) if a.get("id") else None
            # Offset paging over a feed still being written can hand
            # the same row back twice. Counting it twice would double
            # a buy, and everything downstream reads these as
            # decisions the user made.
            if act_id is not None:
                if act_id in seen:
                    continue
                seen.add(act_id)
            if raw_rows is not None:
                raw_rows.append(a)
            out.append(_activity_of(a, account_id, act_id))
        offset += len(rows)
        # Three ways to be finished, in order of how much we trust
        # them: the broker told us the total, the page came back
        # short, or the page was empty.
        if total is not None and offset >= total:
            break
        if len(rows) < limit:
            break
    else:
        _log.warning(
            "snaptrade: activities hit _MAX_ACTIVITY_PAGES (%s) for "
            "account=%s — history is TRUNCATED at %s rows and any "
            "figure derived from it understates the account",
            _MAX_ACTIVITY_PAGES, account_id, len(out),
        )
    return out


def list_activities(
    db: Session, user_id: str, *, start_date: Optional[str] = None,
    end_date: Optional[str] = None, limit: int = 250, client: Any = None,
) -> List[BrokerActivity]:
    """Every transaction across every connected account, newest first.

    PAGINATED, AND THAT IS THE POINT. This used to make one call per account
    and keep whatever single page came back. The broker is under no
    obligation to return newest-first, so an active trader asking for three
    years got some arbitrary 250 rows and no indication the rest existed —
    and every number computed from this feed was wrong for exactly the
    people with the most history.

    `limit` is the PAGE size now, not a budget. `start_date`/`end_date` are
    ISO dates and still do the real narrowing.

    Sorting happens once, at the end, over everything from every account —
    which is what makes "newest first" a promise instead of a coincidence.
    """
    out: List[BrokerActivity] = []
    attempted = failed = 0
    for api, st_user, secret, account_id in _each_account(db, user_id, client):
        attempted += 1
        try:
            out.extend(_account_activities(
                api, st_user, secret, account_id,
                start_date=start_date, end_date=end_date, limit=limit,
            ))
        except Exception:  # noqa: BLE001
            failed += 1
            _log.exception("snaptrade: activities read failed for %s", account_id)

    if attempted and failed == attempted:
        # Not "you have no trades" — we could not read any of them.
        raise SnapTradeReadFailed(
            f"all {attempted} account activity read(s) failed"
        )

    out.sort(key=lambda a: a.trade_date or "", reverse=True)
    return out


@dataclass
class UnreadAccount:
    """An account whose history could not be read. Named on screen (R63)."""
    account_id: str
    name: Optional[str]
    institution_name: Optional[str]


@dataclass
class ActivityHistory:
    """The whole history the broker gives, from every account that answered."""
    activities: List[BrokerActivity]
    accounts_read: int
    unread: List[UnreadAccount]


def _date_text(value: Any) -> str:
    iso = _iso(value)
    return iso[:10] if iso else ""


def _log_activity_shape(ordinal: int, rows: List[Dict[str, Any]]) -> None:
    """Shapes and counts only (Slice H): how many rows of each `type`, which of
    `symbol` / `option_symbol` they carry, the `option_type` markers, and the
    first and last date. NO symbols, NO amounts, NO account numbers — the
    account is named by its position in the list. This is how the option
    handling is checked against a real record."""
    types: Dict[str, int] = {}
    actions: Dict[str, int] = {}
    with_symbol = with_option = with_both = 0
    marker_no_contract = no_marker = 0
    events = {"units": 0, "price": 0, "option_symbol": 0}
    dates: List[str] = []
    for a in rows:
        t = str(a.get("type") or "NONE").upper()
        types[t] = types.get(t, 0) + 1
        has_sym = bool(a.get("symbol"))
        has_opt = bool(a.get("option_symbol"))
        with_symbol += has_sym
        with_option += has_opt
        with_both += has_sym and has_opt
        if a.get("option_type"):
            k = str(a.get("option_type")).upper()
            actions[k] = actions.get(k, 0) + 1
            marker_no_contract += not has_opt
        elif has_opt and t in ("BUY", "SELL"):
            no_marker += 1          # the side will be inferred
        if t in ("OPTIONEXPIRATION", "OPTIONASSIGNMENT", "OPTIONEXERCISE"):
            events["units"] += a.get("units") is not None
            events["price"] += a.get("price") is not None
            events["option_symbol"] += has_opt
        d = _date_text(a.get("trade_date"))
        if d:
            dates.append(d)
    _log.info(
        "snaptrade: activity_shape account=#%d rows=%d types=%s symbol=%d "
        "option_symbol=%d both=%d option_type=%s option_type_no_contract=%d "
        "option_no_marker=%d option_events_with=%s first=%s last=%s",
        ordinal, len(rows), dict(sorted(types.items())), with_symbol,
        with_option, with_both, dict(sorted(actions.items())),
        marker_no_contract, no_marker, events,
        min(dates) if dates else None, max(dates) if dates else None,
    )


def read_activity_history(
    db: Session, user_id: str, *, client: Any = None, limit: int = 250,
) -> ActivityHistory:
    """The WHOLE history, every account, with the ones that failed named.

    Slice H: the range never goes to the broker any more (R59) — a sale in a
    one-month view of shares bought a year ago needs that year's purchase.
    One account failing is reported in `unread` rather than only logged (R63);
    every account failing raises `SnapTradeReadFailed`.
    """
    reg = get_registration(db, user_id)
    if reg is None:
        return ActivityHistory(activities=[], accounts_read=0, unread=[])
    api = client or _client()
    secret = decrypt_secret(reg.user_secret_encrypted)
    out: List[BrokerActivity] = []
    unread: List[UnreadAccount] = []
    attempted = 0
    for account in list_accounts(db, user_id, client=api):
        account_id = str(account.get("id") or "")
        if not account_id:
            continue
        attempted += 1
        raw: List[Dict[str, Any]] = []
        try:
            out.extend(_account_activities(
                api, reg.user_id, secret, account_id,
                start_date=None, end_date=None, limit=limit, raw_rows=raw,
            ))
            _log_activity_shape(attempted, raw)
        except Exception:  # noqa: BLE001
            _log.exception("snaptrade: activities read failed for %s", account_id)
            unread.append(UnreadAccount(
                account_id=account_id,
                name=account.get("name"),
                institution_name=account.get("institution_name"),
            ))
    if attempted and len(unread) == attempted:
        raise SnapTradeReadFailed(f"all {attempted} account activity read(s) failed")
    out.sort(key=lambda a: a.trade_date or "", reverse=True)
    return ActivityHistory(
        activities=out, accounts_read=attempted - len(unread), unread=unread,
    )


def list_recent_orders(
    db: Session, user_id: str, *, days: int = 30, client: Any = None,
) -> List[Dict[str, Any]]:
    """Orders the broker has on file — including ones placed elsewhere.

    This is how a placed order learns whether it filled: the broker is the
    only party that knows.
    """
    out: List[Dict[str, Any]] = []
    for api, st_user, secret, account_id in _each_account(db, user_id, client):
        try:
            resp = api.account_information.get_user_account_orders(
                user_id=st_user, user_secret=secret,
                account_id=account_id, days=days,
            )
            for o in _body(resp) or []:
                row = dict(o)
                row["account_id"] = account_id
                out.append(row)
        except Exception:  # noqa: BLE001
            _log.exception("snaptrade: orders read failed for %s", account_id)
    return out


# How an order's broker status reads to someone asking "is my order in?".
# SnapTrade maps each broker's own words onto its list on a best-effort
# basis, so anything not named here is passed on as "unknown" rather than
# guessed at.
_ORDER_STATES: Dict[str, str] = {
    **dict.fromkeys(
        ("PENDING", "ACCEPTED", "QUEUED", "TRIGGERED", "ACTIVATED",
         "REPLACE_PENDING", "REPLACED", "CANCEL_PENDING",
         "PENDING_RISK_REVIEW", "CONTINGENT_ORDER"),
        "working",
    ),
    "EXECUTED": "filled",
    "PARTIAL": "partly_filled",
    **dict.fromkeys(
        ("CANCELED", "PARTIAL_CANCELED", "REJECTED", "FAILED", "EXPIRED",
         "STOPPED", "SUSPENDED"),
        "ended",
    ),
}

# How far back the once-a-day order list is searched for a contract. A week
# covers "I placed it on Friday and checked on Monday".
_OPTION_ORDER_DAYS = 7


def option_contract_key(symbol: Any) -> str:
    """An option contract's symbol with the padding taken out.

    The exchanges write "NVDA  270115C00125000", padded to 21 characters; a
    plan carries "NVDA270115C00125000". Both name the same contract.
    """
    return "".join(str(symbol or "").split()).upper()


@dataclass
class OptionOrder:
    """One order for an option contract, as the broker has it."""
    account_id: str
    order_id: Optional[str]
    status: Optional[str]         # the broker's status as SnapTrade mapped it
    state: str                    # working | filled | partly_filled | ended | unknown
    action: Optional[str]         # BUY, SELL, BUY_OPEN, … varies by broker
    quantity: Optional[float]     # contracts
    filled_quantity: Optional[float]
    limit_price: Optional[float]  # per share
    order_type: Optional[str]
    time_in_force: Optional[str]
    time_placed: Optional[str]


def _option_order(row: Dict[str, Any], account_id: str) -> OptionOrder:
    status = str(row.get("status") or "").upper() or None
    placed = row.get("time_placed")
    return OptionOrder(
        account_id=account_id,
        order_id=str(row["brokerage_order_id"]) if row.get("brokerage_order_id") else None,
        status=status,
        state=_ORDER_STATES.get(status or "", "unknown"),
        action=str(row.get("action") or "").upper() or None,
        quantity=_maybe_float(row.get("total_quantity")),
        filled_quantity=_maybe_float(row.get("filled_quantity")),
        limit_price=_maybe_float(row.get("limit_price")),
        order_type=row.get("order_type"),
        time_in_force=row.get("time_in_force"),
        time_placed=placed.isoformat() if hasattr(placed, "isoformat") else (str(placed) if placed else None),
    )


def find_option_orders(
    db: Session, user_id: str, contract_symbol: str, *, client: Any = None,
) -> Tuple[List[OptionOrder], bool]:
    """Orders for one option contract across the user's linked accounts.

    This is how an order the user typed in at their own broker gets
    confirmed: the link can read an account's orders even where it cannot
    place one.

    Returns `(orders, live)`, newest first. Each account is asked twice:

      - its last 24 hours of orders, which SnapTrade always reads from the
        broker at that moment; and
      - its last week, which on most plans is a copy refreshed once a day.

    `live` is False when any account's 24-hour read failed, so the caller
    can say that a just-placed order may not show yet instead of saying it
    is not there.

    Raises `SnapTradeReadFailed` when no account could be read at all — "we
    could not look" must never be reported as "no such order".
    """
    wanted = option_contract_key(contract_symbol)
    found: Dict[Tuple[str, str], OptionOrder] = {}
    accounts = answered = 0
    live = True
    for api, st_user, secret, account_id in _each_account(db, user_id, client):
        accounts += 1
        rows: List[Dict[str, Any]] = []
        ok = False
        try:
            resp = api.account_information.get_user_account_recent_orders(
                user_id=st_user, user_secret=secret,
                account_id=account_id, only_executed=False,
            )
            body = _body(resp) or {}
            rows += list((body.get("orders") if isinstance(body, dict) else body) or [])
            ok = True
        except Exception:  # noqa: BLE001
            live = False
            _log.exception("snaptrade: live orders read failed for %s", account_id)
        try:
            resp = api.account_information.get_user_account_orders(
                user_id=st_user, user_secret=secret, account_id=account_id,
                state="all", days=_OPTION_ORDER_DAYS,
            )
            rows += list(_body(resp) or [])
            ok = True
        except Exception:  # noqa: BLE001
            _log.exception("snaptrade: orders read failed for %s", account_id)
        answered += ok
        for index, raw in enumerate(rows):
            row = dict(raw)
            option = row.get("option_symbol") or {}
            ticker = option.get("ticker") if isinstance(option, dict) else None
            if option_contract_key(ticker) != wanted:
                continue
            order = _option_order(row, account_id)
            # The live list comes first, so its copy of an order wins over
            # the day-old one.
            found.setdefault((account_id, order.order_id or f"row-{index}"), order)
    if accounts and not answered:
        raise SnapTradeReadFailed(f"all {accounts} account order read(s) failed")
    orders = sorted(found.values(), key=lambda o: o.time_placed or "", reverse=True)
    return orders, live


# ── the broker's own figures (revamp G3) ────────────────────────────────────
#
# Both shapes are the SDK's, not guessed (apps/api/CLAUDE.md trap 14). From
# snaptrade-python-sdk 13.0.3:
#
#   get_user_account_return_rates → RateOfReturnResponse (type/rate_of_return_
#   response.py): {"data": [RateOfReturnObject]}, each with `timeframe`
#   ("ALL", "1Y", "YTD", "1M", "1W", "1D"), `return_percent` ("5.97 indicates
#   a 5.97% return over the timeframe" — PERCENT units, not a fraction) and
#   `created_date` ("The date this was fetched").
#
#   get_account_balance_history → AccountValueHistoryResponse (type/account_
#   value_history_response.py): {"history": [AccountValueHistoryItem],
#   "currency": "USD"}, each item `date` and `total_value` — a STRING
#   ("Estimate of the total market value of this account … at the given
#   date"). There is no `data` key: until G3 this function read `data` and
#   returned nothing for every account.


def _log_shape(call: str, account_id: str, body: Any, key: str, count: int) -> None:
    """Trap 14, item 4: nobody has checked these against a real account, so
    say what each one returned. Counts only, never values. A 200 body that
    lacks the expected key is logged with its key names, so a shape the SDK
    types don't describe shows up in Railway's log instead of as an empty
    screen."""
    _log.info("snaptrade: %s account=%s rows=%d", call, account_id, count)
    if count == 0:
        keys = sorted(str(k) for k in body.keys()) if hasattr(body, "keys") else [type(body).__name__]
        # An empty body is the broker reporting none; a body with other keys
        # is a shape the SDK types did not predict.
        if keys and key not in keys:
            _log.warning("snaptrade: %s account=%s no %r in body; keys=%s", call, account_id, key, keys)


def _finite_float(value: Any) -> Optional[float]:
    """A number the JSON response can carry: "NaN" and "inf" parse as floats
    but would make the route 500, so they are None, like any unreadable value."""
    number = _maybe_float(value)
    return number if number is not None and math.isfinite(number) else None


def _iso(value: Any) -> Optional[str]:
    """A date or datetime from the SDK (or a test's string) as ISO text."""
    if value is None:
        return None
    iso = getattr(value, "isoformat", None)
    return iso() if callable(iso) else str(value)


def _account_return_rates(api: Any, st_user: str, secret: str, account_id: str) -> List[Dict[str, Any]]:
    """One account's return figures. Raises on a failed or refused read."""
    resp = api.account_information.get_user_account_return_rates(
        user_id=st_user, user_secret=secret, account_id=account_id,
    )
    body = _body(resp) or {}
    rows = body.get("data") if hasattr(body, "get") else body
    _log_shape("return_rates", account_id, body, "data", len(rows or []))
    return [{
        "account_id": account_id,
        # Plain str: the SDK hands back a str subclass.
        "timeframe": str(r["timeframe"]) if r.get("timeframe") is not None else None,
        "return_percent": _finite_float(r.get("return_percent")),
        "created_date": _iso(r.get("created_date")),
    } for r in rows or []]


def _account_balance_history(api: Any, st_user: str, secret: str, account_id: str) -> List[Dict[str, Any]]:
    """One account's value history. Raises on a failed or refused read."""
    resp = api.account_information.get_account_balance_history(
        user_id=st_user, user_secret=secret, account_id=account_id,
    )
    body = _body(resp) or {}
    history = body.get("history") if hasattr(body, "get") else None
    currency = body.get("currency") if hasattr(body, "get") else None
    _log_shape("balance_history", account_id, body, "history", len(history or []))
    return [{
        "account_id": account_id,
        "date": _iso(item.get("date")),
        # The SDK types this as a string. Unreadable → None, never
        # 0: a zero would read as an empty account.
        "total_value": _finite_float(item.get("total_value")),
        "currency": str(currency) if currency is not None else None,
    } for item in history or []]


def get_return_rates(
    db: Session, user_id: str, *, client: Any = None,
) -> List[Dict[str, Any]]:
    """The broker's own performance numbers, per account and timeframe.

    Deliberately the BROKER's calculation rather than ours. We do not know
    the deposits and withdrawals that make a return figure meaningful, and a
    number we computed from an incomplete picture would be worse than one we
    simply passed through. `return_percent` is passed through in the SDK's
    own units: 5.97 means 5.97%.

    A failed account is logged and left out — the website's contract. The
    phone reads `get_broker_figures`, which names the refusal instead.
    """
    out: List[Dict[str, Any]] = []
    for api, st_user, secret, account_id in _each_account(db, user_id, client):
        try:
            out.extend(_account_return_rates(api, st_user, secret, account_id))
        except Exception:  # noqa: BLE001
            _log.exception("snaptrade: return rates failed for %s", account_id)
    return out


def get_balance_history(
    db: Session, user_id: str, *, client: Any = None,
) -> List[Dict[str, Any]]:
    """Account value over time — the broker's estimate, one row per date."""
    out: List[Dict[str, Any]] = []
    for api, st_user, secret, account_id in _each_account(db, user_id, client):
        try:
            out.extend(_account_balance_history(api, st_user, secret, account_id))
        except Exception:  # noqa: BLE001
            _log.exception("snaptrade: balance history failed for %s", account_id)
    return out


@dataclass
class FigureRefusal:
    """One figure the broker would not give for one account (Slice H, R63)."""
    account_id: str
    name: Optional[str]
    institution_name: Optional[str]
    figure: str                 # "returns" | "values"
    status: Optional[int]       # the HTTP status the broker gave, when it gave one
    kind: str                   # "refused" (401/403) | "failed" (anything else)


@dataclass
class BrokerFigures:
    returns: List[Dict[str, Any]]
    values: List[Dict[str, Any]]
    refused: List[FigureRefusal]
    accounts: int


def _status_of(exc: BaseException) -> Optional[int]:
    status = getattr(exc, "status", None)
    try:
        return int(status) if status is not None else None
    except (TypeError, ValueError):
        return None


def get_broker_figures(
    db: Session, user_id: str, *, client: Any = None,
) -> BrokerFigures:
    """The broker's return figures and account values, with every refusal named.

    The same two reads as `get_return_rates` / `get_balance_history`, but a
    figure the broker refused is reported per account and per figure with
    the status it gave, instead of reading as "none" (Slice H, R63). On
    2026-12-11 both answered 403 on Jimmy's account and the phone saw an
    empty list.
    """
    reg = get_registration(db, user_id)
    if reg is None:
        return BrokerFigures(returns=[], values=[], refused=[], accounts=0)
    api = client or _client()
    secret = decrypt_secret(reg.user_secret_encrypted)
    out = BrokerFigures(returns=[], values=[], refused=[], accounts=0)
    readers = (
        ("returns", _account_return_rates, out.returns),
        ("values", _account_balance_history, out.values),
    )
    for account in list_accounts(db, user_id, client=api):
        account_id = str(account.get("id") or "")
        if not account_id:
            continue
        out.accounts += 1
        for figure, read, into in readers:
            try:
                into.extend(read(api, reg.user_id, secret, account_id))
            except Exception as exc:  # noqa: BLE001
                status = _status_of(exc)
                _log.warning(
                    "snaptrade: %s refused account=%s status=%s", figure, account_id, status,
                )
                out.refused.append(FigureRefusal(
                    account_id=account_id,
                    name=account.get("name"),
                    institution_name=account.get("institution_name"),
                    figure=figure,
                    status=status,
                    kind="refused" if status in (401, 403) else "failed",
                ))
    return out


# ── account value (revamp A2) ───────────────────────────────────────────────
#
# What a trade is sized against. One provider call — the value is already on
# the account record `list_user_accounts` returns, so no per-account request.
#
# `balance.total` is, in the SDK's own words (type/account_balance.py,
# snaptrade-python-sdk 13.0.3): "Total market value of this account (includes
# cash, equity, fixed income, etc). This value is directly obtained from the
# brokerage and should reflect the most accurate value of the account." Its
# model (model/account_balance.py) gives it `amount` and `currency`.
#
# A missing value is None, never 0: a zero would size every trade to nothing
# and read as "your account is empty".

# Accounts that hold money a trade is not sized against.
_NOT_COUNTED_STATUS = {"closed", "archived", "unavailable"}
_NOT_COUNTED_CATEGORY = {"DEPOSIT", "LOC"}


@dataclass(frozen=True)
class AccountValue:
    account_id: str
    name: Optional[str]
    institution_name: Optional[str]
    number: Optional[str]
    value: Optional[float]
    currency: Optional[str]
    # When the broker last synced the holdings the value comes from.
    as_of: Optional[str]
    counted: bool
    not_counted_because: Optional[str]


@dataclass(frozen=True)
class AccountValues:
    linked: bool
    # Why not linked: "not_configured" | "not_registered" | "no_accounts".
    reason: Optional[str]
    accounts: List[AccountValue]
    total: Optional[float]
    currency: Optional[str]
    # The stalest counted account's `as_of`: the total is only as fresh as
    # that. None when any counted account has no date.
    as_of: Optional[str]
    note: Optional[str]


def _not_counted_because(account: Dict[str, Any]) -> Optional[str]:
    if account.get("is_paper") is True:
        return "A paper (simulated) account"
    status = account.get("status")
    if isinstance(status, str) and status.lower() in _NOT_COUNTED_STATUS:
        return f"The broker reports this account as {status.lower()}"
    category = account.get("account_category")
    if isinstance(category, str) and category.upper() in _NOT_COUNTED_CATEGORY:
        return "A bank deposit account" if category.upper() == "DEPOSIT" else "A line of credit"
    return None


def _iso(value: Any) -> Optional[str]:
    if value is None:
        return None
    if isinstance(value, datetime):
        return value.isoformat()
    text = str(value).strip()
    return text or None


def _oldest(stamps: List[Optional[str]]) -> Optional[str]:
    """The earliest of ISO timestamps, compared as times (offsets differ
    between brokers, so the strings do not sort). None when the list is
    empty or any stamp is missing or unreadable."""
    if not stamps:
        return None
    parsed: List[Tuple[datetime, str]] = []
    for stamp in stamps:
        if not stamp:
            return None
        try:
            moment = datetime.fromisoformat(stamp.replace("Z", "+00:00"))
        except ValueError:
            return None
        if moment.tzinfo is None:
            moment = moment.replace(tzinfo=timezone.utc)
        parsed.append((moment, stamp))
    return min(parsed)[1]


def _account_value(account: Dict[str, Any]) -> AccountValue:
    balance = account.get("balance")
    total = balance.get("total") if isinstance(balance, dict) else None
    amount: Optional[float] = None
    currency: Optional[str] = None
    if isinstance(total, dict):
        amount = _maybe_float(total.get("amount"))
        cur = total.get("currency")
        currency = cur.strip().upper() if isinstance(cur, str) and cur.strip() else None
    sync = account.get("sync_status")
    holdings = sync.get("holdings") if isinstance(sync, dict) else None
    as_of = _iso(holdings.get("last_successful_sync")) if isinstance(holdings, dict) else None
    inst = account.get("institution_name")
    if isinstance(inst, dict):
        inst = inst.get("name")
    excluded = _not_counted_because(account)
    return AccountValue(
        account_id=str(account.get("id") or ""),
        name=account.get("name") or account.get("nickname"),
        institution_name=inst if isinstance(inst, str) else None,
        number=account.get("number") if isinstance(account.get("number"), str) else None,
        value=amount,
        currency=currency,
        as_of=as_of,
        counted=excluded is None,
        not_counted_because=excluded,
    )


def account_values(db: Session, user_id: str, *, client: Any = None) -> AccountValues:
    """The user's linked accounts with their values, and a total to size a
    trade against. Raises on a provider failure; never returns a zero for
    a value it did not get."""
    if not is_configured():
        return AccountValues(False, "not_configured", [], None, None, None, None)
    if get_registration(db, user_id) is None:
        return AccountValues(False, "not_registered", [], None, None, None, None)
    rows = [r for r in list_accounts(db, user_id, client=client) if isinstance(r, dict) and r.get("id")]
    if not rows:
        return AccountValues(False, "no_accounts", [], None, None, None, None)

    accounts = [_account_value(r) for r in rows]
    counted = [a for a in accounts if a.counted]
    valued = [a for a in counted if a.value is not None]
    notes: List[str] = []
    missing = len(counted) - len(valued)
    if missing:
        notes.append(f"{missing} account{'s' if missing != 1 else ''} had no value from the broker.")

    currencies = sorted({a.currency or "?" for a in valued})
    total: Optional[float] = None
    currency: Optional[str] = None
    if len(currencies) > 1:
        notes.append(f"Accounts are in {' and '.join(currencies)}; there is no single total.")
    elif valued:
        total = round(sum(a.value for a in valued if a.value is not None), 2)
        currency = None if currencies[0] == "?" else currencies[0]
    elif counted:
        notes.append("No account had a value from the broker.")
    else:
        notes.append("No account counts toward a total; each says why.")

    # The accounts in the total, not every counted one: an account with no
    # value is not part of the total, so its date says nothing about it.
    as_of = _oldest([a.as_of for a in valued])

    _log.info(
        "snaptrade: account value read accounts=%d counted=%d valued=%d currencies=%d",
        len(accounts), len(counted), len(valued), len(currencies),
    )
    return AccountValues(
        linked=True, reason=None, accounts=accounts, total=total, currency=currency,
        as_of=as_of if total is not None else None, note=" ".join(notes) or None,
    )


# ── helpers ─────────────────────────────────────────────────────────────────


def _body(resp: Any) -> Any:
    """The SDK returns a response object with `.body`; tests pass plain
    dicts and lists. Accept both rather than forcing fixtures to imitate the
    SDK's wrapper."""
    return getattr(resp, "body", resp)


def _instrument_kind(pos: Any) -> Optional[str]:
    """`instrument.kind` as the broker sent it, lower-cased; None when the
    row has no instrument block (the older flat shape)."""
    inst = pos.get("instrument") if isinstance(pos, dict) else None
    kind = inst.get("kind") if isinstance(inst, dict) else None
    return str(kind).strip().lower() or None if kind is not None else None


def _symbol_of(pos: Any) -> Optional[str]:
    """Find the ticker in whichever shape this endpoint returned.

    TWO shapes are live and both must work. The one this code was written
    for nests `symbol.symbol.symbol` — position record, universal symbol,
    ticker string. The one production actually returns puts it at
    `instrument.symbol` (verified against a live Schwab account 2026-08-27).

    Defensive by contract: a shape change should drop ONE position, not
    raise. The `isinstance(pos, dict)` guard is load-bearing — when the
    caller accidentally iterated an envelope dict, `pos` arrived as a KEY
    STRING and the AttributeError took the whole account down.
    """
    if not isinstance(pos, dict):
        return None
    inst = pos.get("instrument")
    if isinstance(inst, dict):
        for key in ("symbol", "raw_symbol"):
            v = inst.get(key)
            if isinstance(v, str) and v.strip():
                return v.strip().upper()
    node: Any = pos.get("symbol")
    for _ in range(3):
        if isinstance(node, str):
            return node.strip().upper() or None
        if isinstance(node, dict):
            node = node.get("symbol")
            continue
        return None
    return None


def _maybe_int(v: Any) -> Optional[int]:
    try:
        return int(v)
    except (TypeError, ValueError):
        return None


def _maybe_float(v: Any) -> Optional[float]:
    try:
        return None if v is None else float(v)
    except (TypeError, ValueError):
        return None


# ── order placement (slice 4c) ──────────────────────────────────────────────
#
# TWO-STEP ONLY. SnapTrade offers `place_force_order` (POST /trade/place),
# which sends an order with no preview. This module never calls it, and
# `tests/test_snaptrade_readonly_guard.py` fails the build if anything does.
#
# The difference is the entire product argument. `get_order_impact` returns
# what the order would actually do — real cost, commission, resulting cash
# — and a trade id. `place_order` can then only execute THAT id. So a user
# cannot have an order placed they did not see priced: the confirmation is
# structural, not a checkbox we remember to render.
#
# Nothing here is automatic. Every call originates in a request the user
# made, one order at a time. There is no scheduled path into these
# functions and no bulk form.


class TradingDisabled(RuntimeError):
    """Order placement is off for this environment. Separate from
    `SnapTradeNotConfigured` because reading holdings and sending orders are
    different decisions — one being on says nothing about the other."""


def is_trading_enabled() -> bool:
    return bool(is_configured() and get_settings().snaptrade_trading_enabled)


def _require_trading() -> None:
    if not is_trading_enabled():
        raise TradingDisabled("SnapTrade order placement is not enabled")


def resolve_symbol_id(
    db: Session, user_id: str, account_id: str, ticker: str, *, client: Any = None
) -> Optional[str]:
    """Ticker -> SnapTrade `universal_symbol_id`.

    The trading endpoints take an opaque symbol id, not "NVDA", and the id
    is scoped to the account's brokerage — the same ticker can differ
    between brokers. Resolving per account rather than globally is why this
    takes `account_id`.

    ON `reference_data`, NOT `trading`. It reads as a trading call and it is
    the first step of placing an order, so it was written as
    `api.trading.symbol_search_user_account` — which does not exist. That is
    an AttributeError on the first preview a user ever runs, i.e. the first
    time anyone presses Place.

    Invisible to the whole suite, because every test here injects a
    `MagicMock` client and a mock answers to any attribute you ask it for.
    Third instance of trap #14 in this integration, after
    `get_user_account_positions` and the `SnapTrade(client_id=...)`
    constructor. `tests/test_snaptrade_sdk_contract.py` now checks every
    call against the installed SDK instead of against memory.
    """
    reg = get_registration(db, user_id)
    if reg is None:
        return None
    api = client or _client()
    resp = api.reference_data.symbol_search_user_account(
        user_id=reg.user_id,
        user_secret=decrypt_secret(reg.user_secret_encrypted),
        account_id=account_id,
        substring=ticker,
    )
    wanted = ticker.strip().upper()
    for row in _body(resp) or []:
        # Exact ticker only. A substring search for "NV" happily returns
        # NVDA, NVR and NVAX; placing an order against "closest match"
        # is not a mistake worth risking to save the user a tap.
        if str(row.get("symbol", "")).strip().upper() == wanted:
            sid = row.get("id")
            return str(sid) if sid else None
    return None


def preview_order(
    db: Session,
    user_id: str,
    *,
    account_id: str,
    ticker: str,
    action: str,
    units: Optional[float] = None,
    notional: Optional[float] = None,
    order_type: str = "Market",
    time_in_force: str = "Day",
    price: Optional[float] = None,
    client: Any = None,
) -> Dict[str, Any]:
    """Price the order without sending it. Returns the impact plus the
    `trade_id` that `place_order` will need.

    This is the ONLY way to obtain a trade id, which is what makes the
    preview impossible to skip.
    """
    _require_trading()
    reg = get_registration(db, user_id)
    if reg is None:
        raise RuntimeError("No brokerage connection for this user.")
    if (units is None) == (notional is None):
        raise ValueError("Send exactly one of `units` or `notional`.")
    if units is not None and units <= 0:
        raise ValueError("units must be positive")
    if notional is not None and notional <= 0:
        raise ValueError("notional must be positive")
    if action.upper() not in {"BUY", "SELL"}:
        raise ValueError("action must be BUY or SELL")

    api = client or _client()
    symbol_id = resolve_symbol_id(
        db, user_id, account_id, ticker, client=api
    )
    if not symbol_id:
        raise RuntimeError(f"{ticker} is not tradable in this account.")

    resp = api.trading.get_order_impact(
        user_id=reg.user_id,
        user_secret=decrypt_secret(reg.user_secret_encrypted),
        account_id=account_id,
        action=action.upper(),
        universal_symbol_id=symbol_id,
        order_type=order_type,
        time_in_force=time_in_force,
        # SnapTrade takes one or the other. Passing `units=None` explicitly
        # would send a null; omit the key that is not in play.
        **({"units": units} if units is not None else {"notional_value": notional}),
        price=price,
    )
    body = _body(resp) or {}
    trade = body.get("trade") or {}
    trade_id = trade.get("id") or body.get("id")
    if not trade_id:
        raise RuntimeError("SnapTrade returned no trade id for this preview.")
    # The broker's own count wins over ours. On a dollar-sized buy `units`
    # is None — the whole point is that we did not pick a share count — and
    # SnapTrade prices the notional and reports back what it will actually
    # buy. That number is what belongs on the ticket.
    filled_units = _maybe_float(trade.get("units"))
    return {
        "trade_id": str(trade_id),
        "symbol": ticker.strip().upper(),
        "action": action.upper(),
        "units": filled_units if filled_units is not None else units,
        "estimated_commission": _maybe_float(body.get("estimated_commission")),
        "remaining_cash": _maybe_float(body.get("remaining_cash")),
        "raw": body,
    }


def place_previewed_order(
    db: Session, user_id: str, trade_id: str, *, client: Any = None
) -> Dict[str, Any]:
    """Send an order the user has already seen priced.

    Takes ONLY a trade id — deliberately. There is no path here that
    accepts a symbol and a quantity, so no caller can assemble an order and
    send it in one motion. To place anything you must first have previewed
    it, which means the user saw the cost.
    """
    _require_trading()
    reg = get_registration(db, user_id)
    if reg is None:
        raise RuntimeError("No brokerage connection for this user.")
    if not trade_id:
        raise ValueError("trade_id is required")

    api = client or _client()
    resp = api.trading.place_order(
        user_id=reg.user_id,
        user_secret=decrypt_secret(reg.user_secret_encrypted),
        trade_id=trade_id,
    )
    body = _body(resp) or {}
    _log.info(
        "snaptrade order placed user=%s trade_id=%s status=%s",
        user_id, trade_id, body.get("status"),
    )
    return dict(body)
