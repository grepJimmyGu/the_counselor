"""SnapTrade — brokerage connection and order placement.

Status, connect-a-broker, read holdings (slice 3), and place an order
(slice 4c).

ORDER PLACEMENT IS TWO ROUTES, and the split is the safety property.
`/orders/preview` prices an order and returns a trade id; `/orders/place`
takes ONLY that id. No route accepts a symbol and a quantity and sends it,
so nothing can place an order the user has not seen priced.

NOTHING IN THIS MODULE RETURNS `user_secret_encrypted`, and no response
model has a field it could be serialised into. The plaintext exists only
inside `snaptrade_service` for the duration of a call.
"""

from __future__ import annotations

import logging
from datetime import datetime, timezone
from typing import List, Optional

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, model_validator
from sqlalchemy.orm import Session

from app.api.deps import get_current_user
from app.db.session import get_db
from app.models.user import User
from app.services import snaptrade_service as st

_log = logging.getLogger("livermore.api.snaptrade")

router = APIRouter(prefix="/api/snaptrade", tags=["snaptrade"])


class SnapTradeStatus(BaseModel):
    """Deliberately says whether the FEATURE is available separately from
    whether this USER has connected. "Not set up yet" and "we can't offer
    this right now" are different problems and the UI should not blur
    them into one dead end."""
    configured: bool
    registered: bool
    connected_accounts: int
    last_synced_at: Optional[str] = None
    # Separate from `configured`: reading holdings can be on while order
    # placement is off, and the UI must not offer a Place button that 503s.
    trading_enabled: bool = False


class ConnectRequest(BaseModel):
    """`return_path` is a SITE-RELATIVE PATH, never a URL. The server builds
    the origin from its own config — see `return_url_for`. Accepting a full
    URL here would be an open redirect on the step where we have just asked
    someone to trust us with a brokerage login."""
    return_path: Optional[str] = None
    # Set to one of the user's own account ids to re-authorise that account's
    # connection WITH permission to place orders. Connections are read-only
    # until this is done; see `connection_portal_url`.
    trading_account_id: Optional[str] = None


class ConnectResponse(BaseModel):
    redirect_uri: str


class BrokerPositionView(BaseModel):
    account_id: str
    symbol: str
    units: float
    average_purchase_price: Optional[float] = None
    last_price: Optional[float] = None
    open_pnl: Optional[float] = None
    # The broker's own classification (PRD-43a §3.8.4). A sweep fund belongs
    # in the holdings table — it is real money — but never in an analytic
    # that reads holdings as decisions someone made.
    cash_equivalent: bool = False
    # The broker's `instrument.kind`, as sent (lower-cased), e.g. "stock",
    # "etf", "option"; null on the older flat shape (revamp H3).
    kind: Optional[str] = None
    # When the broker fetched these positions from the brokerage
    # (`data_freshness.as_of`); null when the broker gave none.
    as_of: Optional[str] = None


def _require_configured() -> None:
    if not st.is_configured():
        # 503, not 500: the integration is switched off, which is an
        # operator state and not the caller's fault.
        raise HTTPException(
            status_code=503,
            detail="Brokerage connections aren't available right now.",
        )


def _drop_history(user_id: str) -> None:
    """Forget the hour's trading history (and the timing view built on it)."""
    from app.api.routes import mirror as mirror_routes
    from app.services import trade_history_store

    trade_history_store.drop(user_id)
    mirror_routes._CACHE.pop(f"timing:{user_id}", None)


def _drop_history_if_accounts_changed(user_id: str, accounts: int) -> None:
    """A broker linked or unlinked since the hour's read: read again next time."""
    from app.services import trade_history_store

    stored = trade_history_store.peek(user_id)
    if stored is not None and stored.accounts_total != accounts:
        _drop_history(user_id)


@router.get("/status", response_model=SnapTradeStatus)
def snaptrade_status(
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> SnapTradeStatus:
    """Safe to call whether or not the feature is configured — it reports
    that rather than erroring, so the UI can hide the entry point instead
    of showing a control that 503s when clicked."""
    if not st.is_configured():
        return SnapTradeStatus(
            configured=False, registered=False, connected_accounts=0,
            trading_enabled=False,
        )
    reg = st.get_registration(db, current_user.id)
    accounts = 0
    if reg is not None:
        try:
            accounts = len(st.list_accounts(db, current_user.id))
            _drop_history_if_accounts_changed(current_user.id, accounts)
        except Exception:  # noqa: BLE001
            # An upstream hiccup must not make the page unrenderable; the
            # user is still registered and the count is cosmetic.
            _log.exception("snaptrade: account count failed user=%s", current_user.id)
    return SnapTradeStatus(
        configured=True,
        trading_enabled=st.is_trading_enabled(),
        registered=reg is not None,
        connected_accounts=accounts,
        last_synced_at=(
            reg.last_synced_at.isoformat()
            if reg is not None and reg.last_synced_at
            else None
        ),
    )


@router.post("/connect", response_model=ConnectResponse)
def snaptrade_connect(
    payload: Optional[ConnectRequest] = None,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> ConnectResponse:
    """A one-time URL where the user authorises their own broker.

    The authorisation happens on SnapTrade's portal against the broker's
    own login. Livermore never sees brokerage credentials — that is the
    whole reason for going through an aggregator rather than asking.
    """
    _require_configured()
    # Linking (or relinking) a broker changes the history: the next read is fresh.
    _drop_history(current_user.id)
    try:
        return ConnectResponse(
            redirect_uri=st.connection_portal_url(
                db, current_user.id,
                return_path=payload.return_path if payload else None,
                trading_account_id=payload.trading_account_id if payload else None,
            )
        )
    except st.SnapTradeNotConfigured:
        raise HTTPException(status_code=503, detail="Brokerage connections aren't available right now.")
    except st.TradingDisabled:
        raise HTTPException(status_code=503, detail="Order placement isn't enabled.")
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
    except Exception as exc:  # noqa: BLE001
        _log.exception("snaptrade: connect failed user=%s", current_user.id)
        raise HTTPException(
            status_code=502,
            detail="Couldn't reach the brokerage connection service.",
        ) from exc


@router.get("/positions", response_model=List[BrokerPositionView])
def snaptrade_positions(
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> List[BrokerPositionView]:
    """What the user's brokers say they hold.

    Read-only, and reported as the BROKER's view — never merged silently
    into a tracked `PositionState`. Livermore's positions carry a strategy
    and an exit ladder; a brokerage holding does not, and quietly
    conflating the two would start a ladder against something the user
    never asked to track.
    """
    _require_configured()
    try:
        rows = st.list_positions(db, current_user.id)
    except st.SnapTradeNotConfigured:
        raise HTTPException(status_code=503, detail="Brokerage connections aren't available right now.")
    except Exception as exc:  # noqa: BLE001
        _log.exception("snaptrade: positions failed user=%s", current_user.id)
        raise HTTPException(
            status_code=502,
            detail="Couldn't read your brokerage positions.",
        ) from exc
    return [
        BrokerPositionView(
            account_id=r.account_id,
            symbol=r.symbol,
            units=r.units,
            average_purchase_price=r.average_purchase_price,
            last_price=r.last_price,
            open_pnl=r.open_pnl,
            cash_equivalent=r.cash_equivalent,
            kind=r.kind,
            as_of=r.as_of,
        )
        for r in rows
    ]


# ── the account, as the broker sees it ──────────────────────────────────────
#
# Four reads that mirror what the brokerage already knows. None of them maps
# a trade onto a Livermore strategy: a user's history is worth seeing on its
# own terms, and a strategy lens would hide every trade that doesn't fit one.


class BrokerActivityView(BaseModel):
    account_id: str
    activity_id: Optional[str] = None
    type: Optional[str] = None          # BUY | SELL | DIVIDEND | FEE | …
    symbol: Optional[str] = None
    units: Optional[float] = None
    price: Optional[float] = None
    amount: Optional[float] = None
    fee: Optional[float] = None
    currency: Optional[str] = None
    # When it HAPPENED. `settlement_date` is when it cleared, days later —
    # only the first is what a person means by "when I bought it".
    trade_date: Optional[str] = None
    settlement_date: Optional[str] = None
    description: Optional[str] = None


@router.get("/activities", response_model=List[BrokerActivityView])
def snaptrade_activities(
    start_date: Optional[str] = None,
    end_date: Optional[str] = None,
    limit: int = 250,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> List[BrokerActivityView]:
    """Buys, sells and dividends across every connected account, newest first.

    `start_date` / `end_date` are ISO dates and are passed straight through —
    "the last year" is a caller decision, not a server default, because the
    right window differs between a page load and a one-off backfill.
    """
    _require_configured()
    try:
        rows = st.list_activities(
            db, current_user.id,
            start_date=start_date, end_date=end_date, limit=limit,
        )
    except st.SnapTradeNotConfigured:
        raise HTTPException(status_code=503, detail="Brokerage connections aren't available right now.")
    except Exception as exc:  # noqa: BLE001
        _log.exception("snaptrade: activities failed user=%s", current_user.id)
        raise HTTPException(status_code=502, detail="Couldn't read your transaction history.") from exc
    return [BrokerActivityView(**vars(r)) for r in rows]


@router.get("/orders", response_model=List[dict])
def snaptrade_orders(
    days: int = 30,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> List[dict]:
    """Orders the broker has on file — including ones placed elsewhere.

    Passed through rather than reshaped: order payloads differ by brokerage
    and inventing a common shape would drop the fields that differ, which are
    usually the ones a user is looking for.
    """
    _require_configured()
    try:
        return st.list_recent_orders(db, current_user.id, days=days)
    except st.SnapTradeNotConfigured:
        raise HTTPException(status_code=503, detail="Brokerage connections aren't available right now.")
    except Exception as exc:  # noqa: BLE001
        _log.exception("snaptrade: orders failed user=%s", current_user.id)
        raise HTTPException(status_code=502, detail="Couldn't read your recent orders.") from exc


class OptionOrderView(BaseModel):
    """One order for an option contract, as the broker has it."""
    account_id: str
    status: Optional[str] = None          # the broker's status, as mapped by SnapTrade
    state: str                            # working | filled | partly_filled | ended | unknown
    action: Optional[str] = None          # BUY, SELL, BUY_OPEN, … varies by broker
    quantity: Optional[float] = None      # contracts
    filled_quantity: Optional[float] = None
    limit_price: Optional[float] = None   # per share
    order_type: Optional[str] = None
    time_in_force: Optional[str] = None
    time_placed: Optional[str] = None


class OptionOrderLookup(BaseModel):
    """What the user's brokers have on file for one option contract."""
    contract: str
    orders: List[OptionOrderView]
    # False when a broker's last-24-hours list could not be read, so only its
    # once-a-day copy was searched and a just-placed order may be missing.
    live: bool


@router.get("/orders/option", response_model=OptionOrderLookup)
def snaptrade_option_orders(
    contract: str,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> OptionOrderLookup:
    """Has an order for this option contract reached the user's broker?

    For an order the user entered at the broker themselves. Reading orders
    needs only the read access every link has, so this works at brokers
    that take no orders from Livermore. It places nothing.
    """
    _require_configured()
    key = st.option_contract_key(contract)
    if not key:
        raise HTTPException(status_code=400, detail="Name the option contract to look for.")
    try:
        orders, live = st.find_option_orders(db, current_user.id, key)
    except st.SnapTradeNotConfigured:
        raise HTTPException(status_code=503, detail="Brokerage connections aren't available right now.")
    except Exception as exc:  # noqa: BLE001
        _log.exception("snaptrade: option orders failed user=%s", current_user.id)
        raise HTTPException(status_code=502, detail="Couldn't read your orders from your brokerage.") from exc
    return OptionOrderLookup(
        contract=key,
        orders=[
            OptionOrderView(**{k: v for k, v in vars(o).items() if k != "order_id"})
            for o in orders
        ],
        live=live,
    )


class ReturnRateView(BaseModel):
    """One of the broker's own return figures for one account and timeframe.

    Fields from the SnapTrade SDK's RateOfReturnObject (13.0.3). The figure is
    the BROKER's: Livermore does not see deposits and withdrawals and computes
    no return of its own.
    """
    account_id: str
    # "ALL", "1Y", "YTD", "1M", "1W" or "1D", as the broker reports it.
    timeframe: Optional[str] = None
    # PERCENT units, as the SDK documents: 5.97 means a 5.97% return.
    return_percent: Optional[float] = None
    # When the broker computed it.
    created_date: Optional[str] = None


class BalancePointView(BaseModel):
    """The broker's estimate of one account's value on one date.

    Fields from the SDK's AccountValueHistoryResponse / AccountValueHistoryItem
    (13.0.3); `currency` is the response's, repeated on each row.
    """
    account_id: str
    date: Optional[str] = None
    # None when the broker's value could not be read, never 0.
    total_value: Optional[float] = None
    currency: Optional[str] = None


@router.get("/performance", response_model=List[ReturnRateView])
def snaptrade_performance(
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> List[dict]:
    """The BROKER's own return rates, per account and timeframe.

    Deliberately theirs and not ours. A return figure is only meaningful
    against the deposits and withdrawals that produced it, and we do not see
    those — a number computed here from an incomplete picture would be worse
    than one passed through.
    """
    _require_configured()
    try:
        return st.get_return_rates(db, current_user.id)
    except st.SnapTradeNotConfigured:
        raise HTTPException(status_code=503, detail="Brokerage connections aren't available right now.")
    except Exception as exc:  # noqa: BLE001
        _log.exception("snaptrade: performance failed user=%s", current_user.id)
        raise HTTPException(status_code=502, detail="Couldn't read your performance.") from exc


@router.get("/balance-history", response_model=List[BalancePointView])
def snaptrade_balance_history(
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> List[dict]:
    """Account value over time — the equity curve the broker keeps."""
    _require_configured()
    try:
        return st.get_balance_history(db, current_user.id)
    except st.SnapTradeNotConfigured:
        raise HTTPException(status_code=503, detail="Brokerage connections aren't available right now.")
    except Exception as exc:  # noqa: BLE001
        _log.exception("snaptrade: balance history failed user=%s", current_user.id)
        raise HTTPException(status_code=502, detail="Couldn't read your balance history.") from exc


class TradedOptionView(BaseModel):
    """An option contract's parts, from the SDK's OptionsSymbol."""
    ticker: str                         # the OCC symbol, padding removed
    kind: Optional[str] = None          # CALL | PUT
    strike: Optional[float] = None
    expiry: Optional[str] = None
    underlying: Optional[str] = None
    is_mini: bool = False


class SymbolSummaryView(BaseModel):
    symbol: str
    trades: int
    buys: int
    sells: int
    realised_pnl: float
    win_rate: Optional[float] = None
    avg_holding_days: Optional[float] = None
    gross_bought: float = 0.0
    # Set when `symbol` is an option contract: its parts, so the contract
    # can be written in words instead of as its ticker (H1b).
    option: Optional[TradedOptionView] = None


class ExitGapSymbolView(BaseModel):
    """One stock's share of the exit figure (revamp I1)."""
    symbol: str
    # Signed: positive = holding would have been worth more.
    dollars: float
    sells_measured: int


class ExitGapView(BaseModel):
    """M1. Positive = holding would have been worth more. Negative = the
    exits added value, which is reported just as plainly."""
    dollars: float
    # `dollars` is a NET, and on a real record a misleading one: the first
    # live account nets +$73,770 of sales that look early against -$37,954
    # that look well-timed. The surface renders both sides, so both must be
    # serialised — the residual alone hands an accusatory figure to someone
    # with roughly as many good exits as bad.
    sold_early_dollars: float = 0.0
    sold_well_dollars: float = 0.0
    is_material: bool
    sells_measured: int
    sells_total: int
    symbols_measured: int
    largest_symbol: Optional[str] = None
    largest_dollars: Optional[float] = None
    # The bar we priced the counterfactual against. `price_bars` is a cache;
    # "worth $N today" over a stale bar is a different claim, so the date is
    # rendered (the date-stamp product invariant).
    as_of: Optional[str] = None
    # Per stock, largest |dollars| first; sums to `dollars` (each rounded to
    # the cent, so the sum may differ from `dollars` by under a cent a row).
    by_symbol: List[ExitGapSymbolView] = []
    excluded: List[List[str]] = []


class ExecutionQualityView(BaseModel):
    """M4. Where each fill landed in its own day's range, priced against that
    day's midpoint — a fill you could plausibly have got, unlike the low."""
    dollars: float
    buy_dollars: float
    sell_dollars: float
    fills_measured: int
    fills_total: int
    buy_percentile: Optional[float] = None
    sell_percentile: Optional[float] = None
    in_worst_tercile: bool = False


class RollUpView(BaseModel):
    """The one sentence. A CEILING — every part is a counterfactual, and the
    rendered copy has to say so rather than hiding it in a tooltip."""
    dollars: float
    exit_gap: float
    fees: float
    execution: float
    components: List[str] = []


class LeftOutCountView(BaseModel):
    """How many trade rows were left out for one reason."""
    # before_history | no_price | no_units | no_date | split_unreconciled |
    # transfer_no_basis | transferred_out | exercised_or_assigned |
    # expired_no_record | unknown_instrument
    reason: str
    count: int


class UnreadAccountView(BaseModel):
    """An account whose history could not be read (R63). Named, never empty."""
    account_id: str
    name: Optional[str] = None
    institution_name: Optional[str] = None


class TradeCoverageView(BaseModel):
    """What the range's figures rest on (Slice H, R58/R64).

    counted + still_open + left_out == trades_read, always. Every buy, sale,
    option expiry/exercise/assignment, reinvested dividend and share transfer
    dated in the range is one of the three; cash rows are `other_rows`.
    """
    trades_read: int = 0
    counted: int = 0
    still_open: int = 0
    left_out: int = 0
    left_out_by_reason: List[LeftOutCountView] = []
    # Counted sales where some of the units had no purchase in the history.
    partly_matched: int = 0
    option_rows: int = 0
    # Option rows with no open/close marker whose side was inferred from
    # what was open; counted so the guess is visible.
    side_inferred: int = 0
    other_rows: int = 0
    accounts_read: int = 0
    accounts_unread: List[UnreadAccountView] = []
    # The first date in the broker's history, and when Livermore read it.
    history_start: Optional[str] = None
    fetched_at: Optional[str] = None
    range_start: Optional[str] = None
    range_end: Optional[str] = None


class TradingBehaviorView(BaseModel):
    """What the user's own record says about how they trade.

    Every field is a count of something they did. Nothing here predicts, and
    nothing scores them.
    """
    window_start: Optional[str] = None
    window_end: Optional[str] = None
    total_buys: int
    total_sells: int
    symbols_traded: int

    round_trips: int
    realised_pnl: float
    fees_paid: float
    wins: int
    losses: int
    win_rate: Optional[float] = None
    avg_win: Optional[float] = None
    avg_loss: Optional[float] = None
    # What you make when right over what you lose when wrong. The number that
    # decides whether a method survives, and the one nobody knows.
    win_loss_ratio: Optional[float] = None
    largest_win: Optional[float] = None
    largest_loss: Optional[float] = None

    avg_holding_days: Optional[float] = None
    median_holding_days: Optional[float] = None
    avg_holding_days_winners: Optional[float] = None
    avg_holding_days_losers: Optional[float] = None
    # The disposition effect, as a yes or no. NULL when either side has no
    # completed trades — a two-trade history cannot support the claim.
    holds_losers_longer: Optional[bool] = None

    top_symbols_by_trades: List[SymbolSummaryView] = []
    top_symbols_by_pnl: List[SymbolSummaryView] = []
    worst_symbols_by_pnl: List[SymbolSummaryView] = []

    # Why the numbers are what they are.
    unmatched_sells: int = 0
    unmatched_sell_symbols: List[str] = []
    open_lots: int = 0

    # What the figures above are computed ON. A number over 9 of 10 symbols
    # is a different claim from one over all 10, and the difference belongs
    # on screen rather than in a docstring.
    symbols_total: int = 0
    symbols_included: int = 0
    excluded: List[List[str]] = []      # [symbol, reason] pairs
    splits_seen: int = 0
    splits_adjusted: int = 0

    # What changing it would have been worth (PRD-43a M1/M4 + the roll-up).
    exit_gap: Optional[ExitGapView] = None
    execution: Optional[ExecutionQualityView] = None
    recoverable: Optional[RollUpView] = None
    # Remedy keys, in the order the surface should offer them. A finding that
    # names no remedy is a verdict, and we do not ship verdicts.
    remedies: List[str] = []
    # Every trade's status over the range (Slice H). Optional so an older
    # client that never reads it is unaffected.
    coverage: Optional[TradeCoverageView] = None


def _range_dates(start_date: Optional[str], end_date: Optional[str]):
    """The range as dates. A malformed one is a 400, never a silent "all"."""
    from app.services.trading_behavior import _parse_date

    out = []
    for name, value in (("start_date", start_date), ("end_date", end_date)):
        if not value:
            out.append(None)
            continue
        parsed = _parse_date(value)
        if parsed is None:
            raise HTTPException(status_code=400, detail=f"{name} must be a date like 2026-01-31.")
        out.append(parsed)
    return out[0], out[1]


def _history_or_raise(db: Session, user_id: str, what: str):
    """The hour's stored history, or the HTTP error a failed read deserves."""
    from app.services import trade_history_store

    try:
        return trade_history_store.get(db, user_id)
    except st.SnapTradeNotConfigured:
        raise HTTPException(status_code=503, detail="Brokerage connections aren't available right now.")
    except Exception as exc:  # noqa: BLE001
        _log.exception("snaptrade: %s read failed user=%s", what, user_id)
        raise HTTPException(status_code=502, detail="Couldn't read your trading history.") from exc


def _ledger_for(db: Session, rows, user_id: str):
    """The history as matchable transactions, split-resolved where we can."""
    from app.services.mirror.portfolio_ledger_service import build_ledger, load_splits
    from app.services.trading_behavior import is_option_like

    symbols = {
        str(r.get("symbol") or "").upper() for r in rows if not is_option_like(r)
    }
    symbols.discard("")
    ledger = build_ledger(rows, {})
    if symbols:
        try:
            # NOT bounded on the start side, deliberately. The split that
            # makes a sale unmatchable can predate the first row we see.
            # `_apply_splits` only applies splits AFTER a trade date, so a
            # split nobody traded across changes nothing.
            splits = load_splits(db, symbols, end=ledger.coverage.window_end)
            ledger = build_ledger(rows, splits)
        except Exception:  # noqa: BLE001
            # Losing the split data degrades honesty, not availability.
            # Logged loudly (trap #20): a silent fallback here means a split
            # position reports a loss that never happened.
            _log.exception("snaptrade: split lookup failed user=%s", user_id)
    return ledger


def _coverage_view(cov, history, start, end) -> TradeCoverageView:
    from app.services.trading_behavior import REASONS

    order = {r: i for i, r in enumerate(REASONS)}
    return TradeCoverageView(
        trades_read=cov.trades_read, counted=cov.counted,
        still_open=cov.still_open, left_out=cov.left_out,
        left_out_by_reason=[
            LeftOutCountView(reason=r, count=n)
            for r, n in sorted(cov.left_out_by_reason.items(), key=lambda kv: order.get(kv[0], 99))
        ],
        partly_matched=cov.partly_matched, option_rows=cov.option_rows,
        side_inferred=cov.side_inferred,
        other_rows=cov.other_rows,
        accounts_read=history.accounts_read,
        accounts_unread=[
            UnreadAccountView(
                account_id=u.account_id, name=u.name, institution_name=u.institution_name,
            ) for u in history.unread
        ],
        history_start=cov.history_start.isoformat() if cov.history_start else None,
        fetched_at=history.fetched_at.isoformat(),
        range_start=start.isoformat() if start else None,
        range_end=end.isoformat() if end else None,
    )


@router.get("/behavior", response_model=TradingBehaviorView)
def snaptrade_behavior(
    start_date: Optional[str] = None,
    end_date: Optional[str] = None,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> TradingBehaviorView:
    """Read the user's own trading record back to them.

    Computed here rather than in the browser: FIFO lot matching is real logic
    that deserves tests, and the same summary will feed strategy
    recommendations later. Two consumers, one implementation.

    SLICE H (2026-12-11): `start_date` / `end_date` no longer go to the broker.
    The whole history is read once an hour (`trade_history_store`) and matched
    whole; the range chooses what is REPORTED — round trips closed in it, the
    buys and sales dated in it, and the exit and fill measurements on its
    trades (R59). This changes the website panel's twelve-month numbers too:
    older purchases are now matched and options are no longer mixed with
    shares.
    """
    _require_configured()
    from app.services.trading_behavior import _in_range, _parse_date, _side, is_option_like, summarize

    # Trap #17: snapshot before anything can commit and expire the instance.
    user_id: str = current_user.id
    start, end = _range_dates(start_date, end_date)

    history = _history_or_raise(db, user_id, "behavior")
    rows = history.rows

    # The broker read above is the slow part and it is a BLOCKING SDK call —
    # this handler is `def` on purpose so FastAPI runs it in a worker thread.
    # `close()` hands the pool connection back now; the session is still
    # usable and checks out a fresh one for the price reads below (#126).
    db.close()

    ledger = _ledger_for(db, rows, user_id)

    b = summarize(
        ledger.transactions, start=start, end=end,
        excluded_rows=ledger.excluded_rows,
        as_of=history.fetched_at.date(),
    )

    # M1 and M4 on the RANGE's trades, shares only: an option contract has
    # no daily bar of its own, and its underlying's bar would price it wrong.
    from app.services.mirror.measurements import (
        exit_gap, execution_quality, load_bars_on, load_latest_closes, recoverable,
    )

    in_range = [
        t for t in ledger.transactions
        if not is_option_like(t) and _in_range(_parse_date(t.get("trade_date")), start, end)
        # A short sale and its cover are not an exit and an entry.
        and str(t.get("type") or "").upper() not in ("SELL_SHORT", "BUY_TO_COVER")
    ]
    skip = {sym for sym, _ in ledger.coverage.excluded}
    gap = exit_gap(in_range, {}, skip_symbols=skip)
    xq = execution_quality(in_range, {})
    try:
        range_symbols = {str(t.get("symbol") or "").upper() for t in in_range} - {""}
        if range_symbols:
            gap = exit_gap(
                in_range,
                load_latest_closes(db, range_symbols),
                skip_symbols=skip,
            )
        pairs = [
            (str(t.get("symbol") or "").upper(), _parse_date(t.get("trade_date")))
            for t in in_range
            if _side(t) in ("BUY", "SELL")
        ]
        pairs = [(sym, when) for sym, when in pairs if sym and when]
        if pairs:
            xq = execution_quality(in_range, load_bars_on(db, pairs))
    except Exception:  # noqa: BLE001
        # Same posture as the split lookup: the description of what they did
        # still stands without the pricing of it. Logged with a traceback
        # (trap #20) — a silently missing headline looks identical to a user
        # who simply has nothing to recover.
        _log.exception("snaptrade: measurement read failed user=%s", user_id)

    roll = recoverable(gap, b.fees_paid, xq)
    remedies = [r for r in (gap.remedy, xq.remedy) if r]

    def _sym(s) -> SymbolSummaryView:
        return SymbolSummaryView(
            symbol=s.symbol, trades=s.trades, buys=s.buys, sells=s.sells,
            realised_pnl=round(s.realised_pnl, 2), win_rate=s.win_rate,
            avg_holding_days=s.avg_holding_days,
            gross_bought=round(s.gross_bought, 2),
            option=TradedOptionView(**s.option) if s.option else None,
        )

    return TradingBehaviorView(
        window_start=b.window_start.isoformat() if b.window_start else None,
        window_end=b.window_end.isoformat() if b.window_end else None,
        total_buys=b.total_buys, total_sells=b.total_sells,
        symbols_traded=b.symbols_traded,
        round_trips=b.round_trips,
        realised_pnl=round(b.realised_pnl, 2),
        fees_paid=round(b.fees_paid, 2),
        wins=b.wins, losses=b.losses, win_rate=b.win_rate,
        avg_win=round(b.avg_win, 2) if b.avg_win is not None else None,
        avg_loss=round(b.avg_loss, 2) if b.avg_loss is not None else None,
        win_loss_ratio=b.win_loss_ratio,
        largest_win=round(b.largest_win, 2) if b.largest_win is not None else None,
        largest_loss=round(b.largest_loss, 2) if b.largest_loss is not None else None,
        avg_holding_days=b.avg_holding_days,
        median_holding_days=b.median_holding_days,
        avg_holding_days_winners=b.avg_holding_days_winners,
        avg_holding_days_losers=b.avg_holding_days_losers,
        holds_losers_longer=b.holds_losers_longer,
        top_symbols_by_trades=[_sym(s) for s in b.top_symbols_by_trades],
        top_symbols_by_pnl=[_sym(s) for s in b.top_symbols_by_pnl],
        worst_symbols_by_pnl=[_sym(s) for s in b.worst_symbols_by_pnl],
        unmatched_sells=b.unmatched_sells,
        unmatched_sell_symbols=b.unmatched_sell_symbols,
        open_lots=b.open_lots,
        symbols_total=ledger.coverage.symbols_total,
        symbols_included=ledger.coverage.symbols_included,
        excluded=[[sym, reason] for sym, reason in ledger.coverage.excluded],
        splits_seen=ledger.coverage.splits_seen,
        splits_adjusted=ledger.coverage.splits_adjusted,
        exit_gap=ExitGapView(
            dollars=round(gap.dollars, 2),
            sold_early_dollars=round(gap.sold_early_dollars, 2),
            sold_well_dollars=round(gap.sold_well_dollars, 2),
            is_material=gap.is_material,
            sells_measured=gap.sells_measured,
            sells_total=gap.sells_total,
            symbols_measured=gap.symbols_measured,
            largest_symbol=gap.largest_symbol,
            largest_dollars=(
                round(gap.largest_dollars, 2)
                if gap.largest_dollars is not None else None
            ),
            as_of=gap.as_of.isoformat() if gap.as_of else None,
            by_symbol=[
                ExitGapSymbolView(symbol=sym, dollars=round(amount, 2), sells_measured=n)
                for sym, amount, n in gap.by_symbol
            ],
            excluded=[[sym, reason] for sym, reason in gap.excluded],
        ),
        execution=ExecutionQualityView(
            dollars=round(xq.dollars, 2),
            buy_dollars=round(xq.buy_dollars, 2),
            sell_dollars=round(xq.sell_dollars, 2),
            fills_measured=xq.fills_measured,
            fills_total=xq.fills_total,
            buy_percentile=xq.buy_percentile,
            sell_percentile=xq.sell_percentile,
            in_worst_tercile=xq.in_worst_tercile,
        ),
        recoverable=RollUpView(
            dollars=round(roll.dollars, 2),
            exit_gap=round(roll.exit_gap, 2),
            fees=round(roll.fees, 2),
            execution=round(roll.execution, 2),
            components=roll.components,
        ),
        remedies=remedies,
        coverage=_coverage_view(b.coverage, history, start, end),
    )


# ── every trade, and the broker's figures with refusals (Slice H1b) ─────────


class TradeRowView(BaseModel):
    """One buy, sale or option event, and what became of it in the analysis."""
    row: int                            # stable within one read (`fetched_at`)
    activity_id: Optional[str] = None
    date: Optional[str] = None
    account_id: str
    instrument: str                     # the stock symbol, or the option contract
    symbol: Optional[str] = None        # the stock, or the option's underlying
    option: Optional[TradedOptionView] = None
    # bought | sold | expired | exercised | assigned | transferred_in |
    # transferred_out | transfer (a transfer the broker sent with no share
    # count, so with no direction)
    side: str
    units: float
    price: Optional[float] = None
    fee: float = 0.0
    status: str                         # counted | open | left_out
    reason: Optional[str] = None        # one of REASONS when left_out
    units_matched: float = 0.0
    # The realised result in dollars, on a counted closing row.
    realised: Optional[float] = None
    # Set when units and price are shown restated for a split after the
    # trade (e.g. 10.0: 100 @ $50 lists as 1,000 @ $5). The basis for
    # matching, not what was typed in; absent when no split applied.
    split_factor: Optional[float] = None


class TradesView(BaseModel):
    rows: List[TradeRowView] = []
    coverage: TradeCoverageView


def _trade_row_view(r) -> TradeRowView:
    from app.services.trading_behavior import _contract_key

    raw = r.row
    option = None
    if r.is_option:
        option = TradedOptionView(
            ticker=_contract_key(raw.get("option_ticker")),
            kind=raw.get("option_kind"), strike=raw.get("strike"),
            expiry=raw.get("expiry"), underlying=raw.get("underlying"),
            is_mini=bool(raw.get("is_mini_option")),
        )
    symbol = raw.get("underlying") if r.is_option else (raw.get("symbol") or None)
    return TradeRowView(
        row=r.index, activity_id=raw.get("activity_id"),
        date=r.when.isoformat() if r.when else None,
        account_id=r.account_id, instrument=r.instrument,
        symbol=symbol, option=option, side=r.side,
        units=round(r.units, 6), price=r.price, fee=round(r.fee, 2),
        status=r.status, reason=r.reason,
        units_matched=round(r.units_matched, 6),
        realised=round(r.realised, 2) if r.realised is not None else None,
        split_factor=_split_factor(raw),
    )


def _split_factor(raw) -> Optional[float]:
    factor = raw.get("_split_factor")
    try:
        value = float(factor) if factor is not None else None
    except (TypeError, ValueError):
        return None
    return value if value is not None and abs(value - 1.0) > 1e-9 else None


@router.get("/trades", response_model=TradesView)
def snaptrade_trades(
    start_date: Optional[str] = None,
    end_date: Optional[str] = None,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> TradesView:
    """Every buy, sale and option event dated in the range, newest first, each
    with its status in the analysis and the reason when it was left out.

    Read from the hour's store (`trade_history_store`), so within the hour it
    asks the broker nothing. The same matching as `/behavior`: the counts
    here are the ones its `coverage` block reports.
    """
    _require_configured()
    from datetime import date as _date

    from app.services.trading_behavior import coverage_of, read_record, rows_in_range

    user_id: str = current_user.id          # trap #17
    start, end = _range_dates(start_date, end_date)
    history = _history_or_raise(db, user_id, "trades")
    db.close()
    ledger = _ledger_for(db, history.rows, user_id)
    record = read_record(
        ledger.transactions, excluded_rows=ledger.excluded_rows,
        as_of=history.fetched_at.date(),
    )
    rows = sorted(
        rows_in_range(record, start, end),
        key=lambda r: (r.when is not None, r.when or _date.min, r.index),
        reverse=True,
    )
    return TradesView(
        rows=[_trade_row_view(r) for r in rows],
        coverage=_coverage_view(coverage_of(record, start, end), history, start, end),
    )


class FigureRefusalView(BaseModel):
    """A figure the broker would not give for one account (R63)."""
    account_id: str
    name: Optional[str] = None
    institution_name: Optional[str] = None
    figure: str                         # returns | values
    status: Optional[int] = None        # the HTTP status the broker gave
    kind: str                           # refused (401/403) | failed


class BrokerFiguresView(BaseModel):
    """The broker's return figures and account values in one answer, with
    every refusal named so the phone never shows "none" for a failed read."""
    returns: List[ReturnRateView] = []
    values: List[BalancePointView] = []
    refused: List[FigureRefusalView] = []
    accounts: int = 0


@router.get("/broker-figures", response_model=BrokerFiguresView)
def snaptrade_broker_figures(
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> BrokerFiguresView:
    """`/performance` and `/balance-history` in one answer, plus `refused`.

    Those two keep their shape for the website, which reads a failed account
    as an empty list. This one names each refusal per account and per
    figure, with the status the broker gave.
    """
    _require_configured()
    user_id: str = current_user.id          # trap #17
    try:
        figures = st.get_broker_figures(db, user_id)
    except st.SnapTradeNotConfigured:
        raise HTTPException(status_code=503, detail="Brokerage connections aren't available right now.")
    except Exception as exc:  # noqa: BLE001
        _log.exception("snaptrade: broker figures failed user=%s", user_id)
        raise HTTPException(status_code=502, detail="Couldn't read your broker's figures.") from exc
    return BrokerFiguresView(
        returns=[ReturnRateView(**r) for r in figures.returns],
        values=[BalancePointView(**v) for v in figures.values],
        refused=[FigureRefusalView(**vars(f)) for f in figures.refused],
        accounts=figures.accounts,
    )


# ── order placement (slice 4c) ──────────────────────────────────────────────
#
# Two endpoints, and the split is the safety property rather than a style
# choice. `/orders/preview` prices an order and returns a trade id;
# `/orders/place` takes ONLY that id. There is no route that accepts a
# symbol and a quantity and sends it, so no client — ours or anyone's —
# can place an order the user has not seen priced.


class BrokerAccountView(BaseModel):
    """Enough to choose an account and know which one you chose.

    A SELL knows its account from the position being sold. A BUY does not —
    you do not own the thing yet — so the buyer has to pick, and picking
    requires seeing the institution and the last digits.
    """
    id: str
    name: Optional[str] = None
    number: Optional[str] = None
    institution_name: Optional[str] = None


@router.get("/accounts", response_model=List[BrokerAccountView])
def snaptrade_accounts(
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> List[BrokerAccountView]:
    """The user's connected brokerage accounts.

    Exists because BUY orders need an account id and cannot get one from a
    position. `/positions` carries `account_id` per holding, which is enough
    to sell — and useless to someone whose account is empty and who wants to
    make their first purchase.
    """
    _require_configured()
    try:
        rows = st.list_accounts(db, current_user.id)
    except st.SnapTradeNotConfigured:
        raise HTTPException(status_code=503, detail="Brokerage connections aren't available right now.")
    except Exception as exc:  # noqa: BLE001
        _log.exception("snaptrade: accounts failed user=%s", current_user.id)
        raise HTTPException(
            status_code=502, detail="Couldn't read your brokerage accounts.",
        ) from exc

    out: List[BrokerAccountView] = []
    for r in rows:
        rid = r.get("id")
        if not rid:
            continue          # an account we cannot address is not an option
        inst = r.get("institution_name")
        if isinstance(inst, dict):
            inst = inst.get("name")
        out.append(BrokerAccountView(
            id=str(rid),
            name=r.get("name") or r.get("nickname"),
            number=r.get("number"),
            institution_name=inst,
        ))
    return out


class AccountValueItem(BaseModel):
    account_id: str
    name: Optional[str] = None
    institution_name: Optional[str] = None
    # As the provider masks it.
    number: Optional[str] = None
    # The account's whole market value (cash and positions), as the broker
    # reports it. None when the broker gave none — never 0.
    value: Optional[float] = None
    currency: Optional[str] = None
    # When the broker last synced the holdings behind `value`.
    as_of: Optional[str] = None
    counted: bool
    not_counted_because: Optional[str] = None


class AccountValueView(BaseModel):
    """What a trade is sized against (revamp A2).

    `linked` is false for every case with nothing to size against, and
    `reason` says which; the app treats them all alike. `total` is null,
    never 0, when there is no honest single number, and `note` says why.
    """
    linked: bool
    reason: Optional[str] = None   # not_configured | not_registered | no_accounts
    accounts: List[AccountValueItem] = []
    total: Optional[float] = None
    currency: Optional[str] = None
    # The stalest date among the accounts in `total`; null when any lacks one.
    as_of: Optional[str] = None
    # When Livermore read it.
    read_at: str
    note: Optional[str] = None


@router.get("/account-value", response_model=AccountValueView)
def snaptrade_account_value(
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> AccountValueView:
    """The linked accounts' values and their total, for sizing a trade.

    Read-only: one provider call, nothing written. Not set up, not
    registered and no accounts are all a 200 with `linked: false`, as
    `/status` reports an unconfigured feature, so the app hides sizing
    rather than handling an error.
    """
    read_at = datetime.now(timezone.utc).isoformat()
    try:
        values = st.account_values(db, current_user.id)
    except st.SnapTradeNotConfigured:
        return AccountValueView(linked=False, reason="not_configured", read_at=read_at)
    except Exception as exc:  # noqa: BLE001
        # Counts and reasons only in the log: no values, no account numbers.
        _log.exception("snaptrade: account value failed user=%s", current_user.id)
        raise HTTPException(status_code=502, detail="Couldn't read your account value.") from exc
    return AccountValueView(
        linked=values.linked,
        reason=values.reason,
        accounts=[
            AccountValueItem(
                account_id=a.account_id, name=a.name, institution_name=a.institution_name,
                number=a.number, value=a.value, currency=a.currency, as_of=a.as_of,
                counted=a.counted, not_counted_because=a.not_counted_because,
            )
            for a in values.accounts
        ],
        total=values.total,
        currency=values.currency,
        as_of=values.as_of,
        read_at=read_at,
        note=values.note,
    )


class PreviewOrderRequest(BaseModel):
    account_id: str
    symbol: str
    action: str                    # "BUY" | "SELL"
    # EXACTLY ONE of these. A sell is sized in shares — you sell what you
    # hold. A buy is sized in dollars, because "how much of my money" is the
    # question a person actually answers, and SnapTrade takes a notional
    # amount natively rather than making us round a share count.
    units: Optional[float] = None
    notional: Optional[float] = None
    order_type: str = "Market"
    time_in_force: str = "Day"
    price: Optional[float] = None  # limit price; ignored for Market

    @model_validator(mode="after")
    def exactly_one_size(self) -> "PreviewOrderRequest":
        if (self.units is None) == (self.notional is None):
            raise ValueError(
                "Send exactly one of `units` or `notional`. Sending both "
                "would let the ticket display one number and transmit "
                "another."
            )
        return self


class PreviewOrderResponse(BaseModel):
    trade_id: str
    symbol: str
    action: str
    # OPTIONAL, and it has to be. A buy is sized in dollars, so there is no
    # share count to send — the broker computes one, and SnapTrade's own
    # `ManualTrade` types it `UnitsNullable`. Requiring it here 500'd every
    # dollar-sized buy for as long as trading was enabled.
    units: Optional[float] = None
    estimated_commission: Optional[float] = None
    remaining_cash: Optional[float] = None


class PlaceOrderRequest(BaseModel):
    """Only an id. Deliberately carries no symbol, quantity or side — those
    were fixed when the user previewed, and accepting them here would let a
    caller preview one order and place a different one."""
    trade_id: str


class PlaceOrderResponse(BaseModel):
    status: Optional[str] = None
    brokerage_order_id: Optional[str] = None


READ_ONLY_LINK = (
    "Your link to this account can read it but can't place orders yet. "
    "Turn on trading for it to continue."
)


def _require_trading() -> None:
    _require_configured()
    if not st.is_trading_enabled():
        raise HTTPException(
            status_code=503,
            detail="Order placement isn't enabled.",
        )


@router.post("/orders/preview", response_model=PreviewOrderResponse)
def preview_order(
    payload: PreviewOrderRequest,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> PreviewOrderResponse:
    """Price an order without sending it. Nothing is transmitted here."""
    _require_trading()
    try:
        out = st.preview_order(
            db, current_user.id,
            account_id=payload.account_id,
            ticker=payload.symbol,
            action=payload.action,
            units=payload.units,
            notional=payload.notional,
            order_type=payload.order_type,
            time_in_force=payload.time_in_force,
            price=payload.price,
        )
        # Serialised INSIDE the try on purpose. When this raised outside it,
        # a response the model rejected surfaced as a bare 500 with no log
        # line — which is how the dollar-sized buy stayed invisible.
        return PreviewOrderResponse(**{
            k: out[k] for k in PreviewOrderResponse.model_fields if k in out
        })
    except st.TradingDisabled:
        raise HTTPException(status_code=503, detail="Order placement isn't enabled.")
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
    except Exception as exc:  # noqa: BLE001
        _log.exception("snaptrade: preview failed user=%s", current_user.id)
        if st.is_trading_not_permitted(exc):
            try:
                allows, broker = st.trading_support(db, current_user.id, payload.account_id)
            except Exception:  # noqa: BLE001 - the lookup is a courtesy, not the answer
                _log.exception("snaptrade: trading support lookup failed user=%s", current_user.id)
                allows, broker = None, None
            if allows is False:
                # The broker does not offer trading here at all. Saying "turn
                # on trading" would send the user to a login that cannot help.
                raise HTTPException(
                    status_code=400, detail=st.trading_unsupported_message(broker),
                ) from exc
            # 409: nothing is wrong with the order. The link to this account
            # was authorised to read it, not to trade in it, and the user can
            # change that. The app offers the re-authorisation on this status.
            raise HTTPException(status_code=409, detail=READ_ONLY_LINK) from exc
        # The broker's own sentence when it gave one ("Insufficient buying
        # power"), never the raw exception: that is headers and a body dump.
        # Our own errors ("NVDA is not tradable in this account.") are already
        # sentences; only an SDK error needs the sentence dug out of it.
        from_sdk = hasattr(exc, "body")
        reason = st.broker_reason(exc) if from_sdk else str(exc)
        raise HTTPException(
            status_code=502,
            detail=reason or "Couldn't price this order with your brokerage.",
        ) from exc


@router.post("/orders/place", response_model=PlaceOrderResponse)
def place_order(
    payload: PlaceOrderRequest,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> PlaceOrderResponse:
    """Send an order the user has already previewed.

    This is the one route in the product that moves real money. It takes a
    trade id and nothing else, so it can only ever execute an order that
    was priced first and shown to the person placing it.
    """
    _require_trading()
    try:
        body = st.place_previewed_order(db, current_user.id, payload.trade_id)
    except st.TradingDisabled:
        raise HTTPException(status_code=503, detail="Order placement isn't enabled.")
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
    except Exception as exc:  # noqa: BLE001
        _log.exception("snaptrade: place failed user=%s", current_user.id)
        raise HTTPException(status_code=502, detail="Couldn't place the order.") from exc
    return PlaceOrderResponse(
        status=body.get("status"),
        brokerage_order_id=body.get("brokerage_order_id") or body.get("id"),
    )
