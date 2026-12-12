"""What a person's own trading record says about how they trade.

Pure arithmetic over a transaction log. No prediction, no scoring, no
"trading personality" — every number here is something the user did, counted
back to them.

WHY THIS EXISTS. People do not know their own trading. They remember the
winners and the last loss, and almost nobody knows their own average holding
period, their win rate, or the ratio between what they make when right and
lose when wrong. That ratio decides whether a method survives, and it is
invisible without doing this sum.

THE ONE FINDING WORTH BUILDING FOR. The disposition effect — selling winners
early and holding losers — is the best-documented pattern in retail trading,
and a transaction log measures it directly: compare the average holding
period of profitable round-trips against unprofitable ones. If losers are
held meaningfully longer, that is the effect, in the user's own numbers.
It is not a claim about the future; it is a description of the past.

WHAT THIS DELIBERATELY DOES NOT COMPUTE
  - Total account return. Meaningless without deposits and withdrawals,
    which we never see. The broker's own figure is passed through instead.
  - Unrealised P/L. The broker reports `open_pnl` per position; recomputing
    it from a truncated log would be a worse number with our name on it.
  - Anything predictive. "You should trade less" is advice; "your median
    hold is 4 days" is a fact.

MATCHING IS FIFO, PER ACCOUNT, PER INSTRUMENT. Never across accounts: the same
ticker held at two brokers is two positions, and crossing them would invent
round-trips that never happened.

━━ EVERY TRADE HAS ONE STATUS (revamp Slice H, R58–R60) ━━━━━━━━━━━━━━━━━━━━━━

Until 2026-12-11 a buy or a sale could fall out of this arithmetic with no
count: an option row with no stock symbol was skipped, an option row carrying
the underlying's symbol was matched against the shares, a short sale read as
a sale with no purchase, and a dividend reinvestment was not a purchase at
all. Jimmy's first real look at "Your trading" found trades missing.

`read_record()` now gives every trade row exactly one status:

  counted   — it is part of a completed round trip (a closing row that matched,
              or an opening row whose units were all closed);
  open      — an opening row with units still held;
  left_out  — with ONE reason from `REASONS`.

The statuses add up to the trade rows read, always; a test holds that on
every fixture. Cash rows (dividends, interest, fees, deposits) are not trades
and are counted separately as `other_rows`, so nothing disappears.

  * An OPTION CONTRACT IS ITS OWN INSTRUMENT, keyed on the contract's ticker
    whenever the row carries one — whichever way the broker fills `symbol` on
    that row. Its dollars use the contract multiplier (100, or 10 for a mini).
  * LONG AND SHORT. Sell-to-open and SELL_SHORT open a short lot; buy-to-close
    and BUY_TO_COVER close it. A plain stock sale with nothing open is never
    assumed to be a short: it is `before_history`.
  * EXPIRY closes the open lots of the contract at zero. EXERCISE and
    ASSIGNMENT close the option lot with no round trip (`exercised_or_assigned`);
    the premium is not moved into the shares' cost.
  * REI (dividend reinvestment) with a price and units is a purchase. Shares
    that arrive with no cost (a transfer in, a stock dividend) open a lot with
    no basis, and a sale drawing on it is `transfer_no_basis`.
"""

from __future__ import annotations

from collections import defaultdict
from dataclasses import dataclass, field
from datetime import date, datetime, timedelta
from typing import Any, Dict, Iterable, List, Optional, Tuple

__all__ = [
    "REASONS",
    "RoundTrip",
    "SymbolSummary",
    "TradeRow",
    "TradeRecord",
    "Coverage",
    "TradingBehavior",
    "read_record",
    "coverage_of",
    "summarize",
    "instrument_of",
    "is_option_row",
    "is_option_like",
]

# The closed list of reasons a trade row is left out. The phone phrases each
# one; adding a reason is a contract change on both sides.
REASONS = (
    "before_history",         # sold (or covered) with nothing open: bought before the broker's history starts
    "no_price",               # a buy or a sale with no price
    "no_units",               # a buy, a sale or a transfer with no units
    "no_date",                # a sale, cover or expiry with no date: it cannot fall in any range
    "split_unreconciled",     # a split in the window that reconciles neither way
    "transfer_no_basis",      # shares that arrived with no cost, and the sale that drew on them
    "transferred_out",        # shares that left the account with no sale
    "exercised_or_assigned",  # an option closed by exercise or assignment
    "expired_no_record",      # an option still open after its expiry with no closing row from the broker
    "unknown_instrument",     # neither a stock symbol nor an option contract we can identify
)

STATUSES = ("counted", "open", "left_out")

# The broker's feed is refreshed once a day, so an expiry, exercise or
# assignment row can arrive a day or two after the contract's date (a Friday
# expiry over a weekend). A contract is `expired_no_record` only once this
# many days have passed after its expiry with nothing from the broker.
EXPIRY_GRACE_DAYS = 3

_EPS = 1e-9


def _parse_date(value: Any) -> Optional[date]:
    """Broker dates arrive as ISO strings, sometimes with a time or a zone."""
    if isinstance(value, date) and not isinstance(value, datetime):
        return value
    if isinstance(value, datetime):
        return value.date()
    if not isinstance(value, str) or not value:
        return None
    text = value.strip().replace("Z", "+00:00")
    try:
        return datetime.fromisoformat(text).date()
    except ValueError:
        try:
            return date.fromisoformat(text[:10])
        except ValueError:
            return None


def _time_key(value: Any) -> str:
    """The time-of-day part, for ordering two trades on the same date. Empty
    when the broker gave a date only."""
    if isinstance(value, datetime):
        return value.isoformat()
    if isinstance(value, str) and len(value) > 10 and value[10] in "T ":
        return value[11:]
    return ""


def _side(activity: Dict[str, Any]) -> Optional[str]:
    """BUY or SELL for a plain trade row; None for anything else.

    Used by the split reconciler, the measurements and the timing engine,
    which work on SHARES only. `read_record` below has its own, fuller
    reading of each row.
    """
    raw = (activity.get("type") or "").strip().upper()
    if raw in {"BUY", "BUY_TO_OPEN", "BUY_TO_COVER"}:
        return "BUY"
    if raw in {"SELL", "SELL_TO_CLOSE", "SELL_SHORT"}:
        return "SELL"
    return None


def _num(value: Any) -> Optional[float]:
    try:
        if value is None:
            return None
        out = float(value)
        return out if out == out else None   # NaN
    except (TypeError, ValueError):
        return None


def _contract_key(ticker: Any) -> str:
    """An OCC ticker with the exchange padding taken out ("AAPL  260116C…")."""
    return "".join(str(ticker or "").split()).upper()


def is_option_row(row: Dict[str, Any]) -> bool:
    """True when the row names an option contract — the ONLY test used, so it
    holds whichever way the broker fills `symbol` on an option row."""
    return bool(_contract_key(row.get("option_ticker")))


def is_option_like(row: Dict[str, Any]) -> bool:
    """An option row, or a row that carries an option marker or event with
    no contract ticker. Kept out of everything that prices shares (the exit
    gap, fills, timing)."""
    return is_option_row(row) or _kind(row) == _UNKNOWN_OPTION


def instrument_of(row: Dict[str, Any]) -> str:
    """What a row is matched under: the contract for an option, else the
    stock symbol. Empty when the row names neither."""
    contract = _contract_key(row.get("option_ticker"))
    if contract:
        return contract
    return str(row.get("symbol") or "").strip().upper()


def _multiplier(row: Dict[str, Any]) -> float:
    if not is_option_row(row):
        return 1.0
    return 10.0 if row.get("is_mini_option") else 100.0


# ── what kind of row this is ────────────────────────────────────────────────

_OPEN_LONG, _CLOSE_LONG, _OPEN_SHORT, _CLOSE_SHORT = "open_long", "close_long", "open_short", "close_short"
_BUY_AUTO, _SELL_AUTO = "buy_auto", "sell_auto"   # option rows with no open/close marker
_EXPIRE, _EXERCISE, _ASSIGN = "expire", "exercise", "assign"
_TRANSFER_IN, _TRANSFER_OUT = "transfer_in", "transfer_out"
# An option row we cannot identify: an open/close marker, or an option event,
# with no contract ticker. Never matched against the stock's lots (R60).
_UNKNOWN_OPTION = "unknown_option"
_CLOSING = (_CLOSE_LONG, _CLOSE_SHORT, _EXPIRE)

_ACTIONS = {"BUY_TO_OPEN", "BUY_TO_CLOSE", "SELL_TO_OPEN", "SELL_TO_CLOSE"}
# Rows that move shares with no sale or purchase. Direction is read from the
# sign of `units` ONLY, never from the type's name or the description; a row
# with no units is `no_units` and touches nothing.
_TRANSFER_TYPES = {
    "STOCK_DIVIDEND", "TRANSFER", "JOURNAL", "TRANSFER_IN", "TRANSFER_OUT",
    "EXTERNAL_ASSET_TRANSFER", "EXTERNAL_ASSET_TRANSFER_IN",
    "EXTERNAL_ASSET_TRANSFER_OUT", "ACATS_IN", "ACATS_OUT",
}
_OPTION_EVENTS = {"OPTIONEXPIRATION", "OPTIONEXERCISE", "OPTIONASSIGNMENT"}


def _action(row: Dict[str, Any]) -> str:
    """The option open/close marker. The SDK puts it in `option_type` on a
    BUY or SELL row (BUY_TO_OPEN…); this code carries it as `option_action`
    so it is never confused with CALL/PUT. A row whose `type` itself is
    BUY_TO_OPEN (some fixtures, older brokers) is read the same way."""
    for key in ("option_action", "option_type"):
        value = str(row.get(key) or "").strip().upper()
        if value in _ACTIONS:
            return value
    return ""


def _kind(row: Dict[str, Any]) -> Optional[str]:
    """What this row does to a position, or None for a cash row."""
    t = str(row.get("type") or "").strip().upper()
    action = _action(row) or (t if t in _ACTIONS else "")
    option = is_option_row(row)
    units = _num(row.get("units"))

    if (action or t in _OPTION_EVENTS) and not option and t in (
        {"BUY", "SELL"} | _ACTIONS | _OPTION_EVENTS
    ):
        # An option marker or event with no contract: an option we cannot
        # identify. Matching it to the stock would price a contract as shares.
        return _UNKNOWN_OPTION

    if t in {"BUY", "BUY_TO_OPEN", "BUY_TO_CLOSE", "BUY_TO_COVER"}:
        if t == "BUY_TO_COVER" or action == "BUY_TO_CLOSE":
            return _CLOSE_SHORT
        if action == "BUY_TO_OPEN" or not option:
            return _OPEN_LONG
        return _BUY_AUTO
    if t in {"SELL", "SELL_TO_OPEN", "SELL_TO_CLOSE", "SELL_SHORT"}:
        if t == "SELL_SHORT" or action == "SELL_TO_OPEN":
            return _OPEN_SHORT
        if action == "SELL_TO_CLOSE" or not option:
            return _CLOSE_LONG
        return _SELL_AUTO
    if t == "REI":
        return _OPEN_LONG
    if t == "OPTIONEXPIRATION":
        return _EXPIRE
    if t == "OPTIONEXERCISE":
        return _EXERCISE
    if t == "OPTIONASSIGNMENT":
        return _ASSIGN
    if t in _TRANSFER_TYPES:
        # A cash transfer names no security: a cash row.
        if not instrument_of(row):
            return None
        # No units: kept as a trade row so `_apply` names it `no_units`.
        return _TRANSFER_OUT if (units is not None and units < 0) else _TRANSFER_IN
    return None


# Same-day ordering when the broker gives no time: openings before closings,
# so a day trade is not read as a sale with nothing open.
_PRIORITY = {
    _OPEN_LONG: 0, _OPEN_SHORT: 0, _TRANSFER_IN: 0,
    _BUY_AUTO: 1, _SELL_AUTO: 1, _CLOSE_LONG: 1, _CLOSE_SHORT: 1,
    _EXPIRE: 2, _EXERCISE: 2, _ASSIGN: 2, _TRANSFER_OUT: 2, _UNKNOWN_OPTION: 2,
}


# ── the record ──────────────────────────────────────────────────────────────


@dataclass
class TradeRow:
    """One trade row as the broker sent it, and what became of it."""
    index: int                       # position in the broker feed (`_row` when given)
    row: Dict[str, Any]
    kind: str
    instrument: str
    account_id: str
    when: Optional[date]
    units: float
    price: Optional[float]
    fee: float
    multiplier: float
    is_option: bool
    status: str = "left_out"
    reason: Optional[str] = None
    units_matched: float = 0.0
    realised: Optional[float] = None    # on a closing row that matched
    resolved: str = ""                  # the kind after an option buy/sell with no marker is read
    # Bookkeeping on opening rows: where its units went.
    _closed_counted: float = 0.0
    _closed_other: Dict[str, float] = field(default_factory=dict)
    _remaining: float = 0.0

    @property
    def side(self) -> str:
        """bought | sold | expired | exercised | assigned | transferred_in |
        transferred_out | transfer (a transfer with no units: no direction)"""
        if self.kind in (_TRANSFER_IN, _TRANSFER_OUT) and self.units <= _EPS:
            # Direction comes from the sign of `units`, and there is none.
            return "transfer"
        if self.kind in (_OPEN_LONG, _CLOSE_SHORT, _BUY_AUTO):
            return "bought"
        if self.kind in (_CLOSE_LONG, _OPEN_SHORT, _SELL_AUTO):
            return "sold"
        if self.kind == _UNKNOWN_OPTION:
            t = str(self.row.get("type") or "").strip().upper()
            if t.startswith("BUY"):
                return "bought"
            if t.startswith("SELL"):
                return "sold"
            return {"OPTIONEXPIRATION": "expired", "OPTIONEXERCISE": "exercised",
                    "OPTIONASSIGNMENT": "assigned"}.get(t, "unknown")
        return {
            _EXPIRE: "expired", _EXERCISE: "exercised", _ASSIGN: "assigned",
            _TRANSFER_IN: "transferred_in", _TRANSFER_OUT: "transferred_out",
        }[self.kind]


@dataclass(frozen=True)
class RoundTrip:
    """One complete decision: opened, later closed.

    For a long position the buy opened it; for a short the sale did.
    `buy_price` / `sell_price` are per share (per contract share for an
    option); `pnl` is in dollars, multiplier applied.

    `holding_days` is None when either leg has no usable date — a real
    condition with some brokers, and one that must not silently count as a
    same-day trade.
    """

    symbol: str                      # the instrument: a stock symbol or an option contract
    account_id: str
    units: float
    buy_price: float
    sell_price: float
    buy_date: Optional[date]
    sell_date: Optional[date]
    holding_days: Optional[int]
    pnl: float
    pnl_pct: Optional[float]
    is_option: bool = False
    is_short: bool = False
    opened: Optional[date] = None
    closed: Optional[date] = None
    closing_index: int = -1

    @property
    def is_win(self) -> bool:
        return self.pnl > 0


@dataclass
class _Lot:
    """An open parcel, long or short, waiting to be closed."""
    units: float
    price: Optional[float]           # None: arrived with no cost
    when: Optional[date]
    fee_per_unit: float
    source: TradeRow


@dataclass
class TradeRecord:
    """Every trade row with its status, and the round trips they made."""
    rows: List[TradeRow] = field(default_factory=list)
    round_trips: List[RoundTrip] = field(default_factory=list)
    other_rows: List[Dict[str, Any]] = field(default_factory=list)
    open_lots: int = 0
    # The first date anywhere in the broker's history, cash rows included.
    history_start: Optional[date] = None


def _take(queue: List[_Lot], units: Optional[float]) -> List[Tuple[_Lot, float]]:
    """Draw up to `units` from the oldest lots (all of them when None)."""
    pieces: List[Tuple[_Lot, float]] = []
    remaining = float("inf") if units is None else units
    while remaining > _EPS and queue:
        lot = queue[0]
        take = min(remaining, lot.units)
        pieces.append((lot, take))
        lot.units -= take
        remaining -= take
        if lot.units <= _EPS:
            queue.pop(0)
    return pieces


def read_record(
    activities: Iterable[Dict[str, Any]],
    *,
    excluded_rows: Optional[Iterable[Tuple[Dict[str, Any], str]]] = None,
    as_of: Optional[date] = None,
) -> TradeRecord:
    """Match the WHOLE history the broker gave, and give every trade a status.

    `excluded_rows` are rows the caller already left out for a reason it
    owns (the split reconciler's `split_unreconciled`); they get that status
    here so the count still adds up.

    `as_of` is the day the history was read. An option lot still open after
    its contract's expiry on that day is `expired_no_record`; with no `as_of`
    nothing is assumed about expiry.
    """
    rec = TradeRecord()
    trades: List[TradeRow] = []
    dates: List[date] = []

    for i, a in enumerate(activities or []):
        when = _parse_date(a.get("trade_date"))
        if when is not None:
            dates.append(when)
        kind = _kind(a)
        if kind is None:
            rec.other_rows.append(a)
            continue
        trades.append(_trade_row(a, kind, when, i))

    for a, reason in excluded_rows or []:
        when = _parse_date(a.get("trade_date"))
        if when is not None:
            dates.append(when)
        kind = _kind(a)
        if kind is None:
            rec.other_rows.append(a)
            continue
        tr = _trade_row(a, kind, when, len(trades))
        tr.status, tr.reason = "left_out", reason
        rec.rows.append(tr)

    rec.history_start = min(dates) if dates else None

    # UNDATED TRADES GO FIRST, and the alternative is worse. A trade with no
    # date cannot be ordered, so either end is arbitrary. Last would run a
    # dated sale before an undated buy we DID see and report the sale as
    # bought before the history; first loses least — we know the basis, just
    # not when, and the round trip says so with `holding_days = None`.
    #
    # Only undated OPENINGS go first. An undated sale, cover or expiry cannot
    # be said to fall in any range, so it adds to no range's result: it runs
    # LAST, uses up what it closes so later sales are not matched to it, and
    # is left out as `no_date` (settled with the planner, 2026-12-11).
    undated = [t for t in trades if t.when is None]
    undated_first = [t for t in undated if t.kind in (_OPEN_LONG, _OPEN_SHORT, _TRANSFER_IN)]
    undated_last = [t for t in undated if t not in undated_first]
    dated = sorted(
        (t for t in trades if t.when is not None),
        key=lambda t: (t.when, _time_key(t.row.get("trade_date")), _PRIORITY[t.kind]),
    )

    longs: Dict[Tuple[str, str], List[_Lot]] = defaultdict(list)
    shorts: Dict[Tuple[str, str], List[_Lot]] = defaultdict(list)

    for tr in undated_first + dated + undated_last:
        rec.rows.append(tr)
        _apply(tr, longs, shorts, rec)

    if as_of is not None:
        # A contract past its expiry with no closing row: not "still open"
        # for ever, and not closed at zero on a guess (an unreported exercise
        # or assignment would read as a worthless expiry).
        for book in (longs, shorts):
            for key, queue in book.items():
                if not queue or not queue[0].source.is_option:
                    continue
                expiry = _parse_date(queue[0].source.row.get("expiry"))
                if expiry is not None and expiry + timedelta(days=EXPIRY_GRACE_DAYS) < as_of:
                    _consume(_take(queue, None), "expired_no_record")

    # Opening rows: their status follows where their units went.
    for tr in rec.rows:
        if tr.status != "pending":
            continue
        if tr._remaining > _EPS:
            tr.status, tr.reason = "open", None
        elif tr._closed_counted > _EPS:
            tr.status, tr.reason = "counted", None
        elif tr._closed_other:
            tr.status = "left_out"
            tr.reason = max(tr._closed_other.items(), key=lambda kv: kv[1])[0]
        else:   # opened and closed nothing — cannot happen with units > 0
            tr.status, tr.reason = "open", None
        tr.units_matched = tr.units - tr._remaining

    rec.open_lots = sum(len(q) for q in longs.values()) + sum(len(q) for q in shorts.values())
    return rec


def _trade_row(a: Dict[str, Any], kind: str, when: Optional[date], i: int) -> TradeRow:
    return TradeRow(
        index=int(a["_row"]) if isinstance(a.get("_row"), int) else i,
        row=a,
        kind=kind,
        instrument=instrument_of(a),
        account_id=str(a.get("account_id") or ""),
        when=when,
        units=abs(_num(a.get("units")) or 0.0),
        price=_num(a.get("price")),
        fee=abs(_num(a.get("fee")) or 0.0),
        multiplier=_multiplier(a),
        is_option=is_option_row(a),
    )


def _open(tr: TradeRow, book: Dict[Tuple[str, str], List[_Lot]], *, no_basis: bool = False) -> None:
    tr.status = "pending"
    tr._remaining = tr.units
    book[(tr.account_id, tr.instrument)].append(_Lot(
        units=tr.units, price=None if no_basis else tr.price, when=tr.when,
        fee_per_unit=(tr.fee / tr.units) if tr.units else 0.0, source=tr,
    ))


def _consume(pieces: List[Tuple[_Lot, float]], reason: str) -> float:
    """Close lots with no round trip (exercise, assignment, transfer out)."""
    total = 0.0
    for lot, take in pieces:
        src = lot.source
        src._remaining -= take
        src._closed_other[reason] = src._closed_other.get(reason, 0.0) + take
        total += take
    return total


def _close(
    tr: TradeRow, pieces: List[Tuple[_Lot, float]], *, close_price: float,
    short: bool, rec: TradeRecord,
) -> Tuple[float, float]:
    """Close lots at `close_price`; returns (units priced, units with no basis)."""
    priced = no_basis = 0.0
    realised = 0.0
    close_fee_per_unit = (tr.fee / tr.units) if tr.units else 0.0
    for lot, take in pieces:
        src = lot.source
        src._remaining -= take
        if lot.price is None:
            no_basis += take
            src._closed_other["transfer_no_basis"] = src._closed_other.get("transfer_no_basis", 0.0) + take
            continue
        priced += take
        src._closed_counted += take
        open_p = lot.price
        gross = ((open_p - close_price) if short else (close_price - open_p)) * take * tr.multiplier
        pnl = gross - (lot.fee_per_unit + close_fee_per_unit) * take
        basis = open_p * take * tr.multiplier
        days = (tr.when - lot.when).days if (tr.when is not None and lot.when is not None) else None
        realised += pnl
        rec.round_trips.append(RoundTrip(
            symbol=tr.instrument, account_id=tr.account_id, units=take,
            buy_price=close_price if short else open_p,
            sell_price=open_p if short else close_price,
            buy_date=tr.when if short else lot.when,
            sell_date=lot.when if short else tr.when,
            holding_days=days, pnl=pnl, pnl_pct=(pnl / basis) if basis else None,
            is_option=tr.is_option, is_short=short,
            opened=lot.when, closed=tr.when, closing_index=tr.index,
        ))
    if priced > _EPS:
        tr.realised = realised
    return priced, no_basis


def _settle_closing(tr: TradeRow, priced: float, no_basis: float) -> None:
    tr.units_matched = priced + no_basis
    if priced > _EPS:
        tr.status, tr.reason = "counted", None
    elif no_basis > _EPS:
        tr.status, tr.reason = "left_out", "transfer_no_basis"
    else:
        tr.status, tr.reason = "left_out", "before_history"


def _apply(
    tr: TradeRow,
    longs: Dict[Tuple[str, str], List[_Lot]],
    shorts: Dict[Tuple[str, str], List[_Lot]],
    rec: TradeRecord,
) -> None:
    key = (tr.account_id, tr.instrument)
    if not tr.instrument or tr.kind == _UNKNOWN_OPTION:
        tr.status, tr.reason = "left_out", "unknown_instrument"
        return

    kind = tr.kind
    if kind == _BUY_AUTO:
        kind = _CLOSE_SHORT if shorts[key] else _OPEN_LONG
    elif kind == _SELL_AUTO:
        # An option sale with nothing long open and no marker: selling to
        # open is common for options, so it opens a short. A STOCK sale is
        # never read this way (see _kind).
        kind = _CLOSE_LONG if longs[key] else _OPEN_SHORT
    tr.resolved = kind

    if tr.when is None and kind in _CLOSING:
        # No date: uses up what it closes, adds to no range's result.
        if kind != _EXPIRE and tr.units <= _EPS:
            tr.status, tr.reason = "left_out", "no_units"
            return
        if kind == _CLOSE_SHORT or (kind == _EXPIRE and not longs[key]):
            queue = shorts[key]
        else:
            queue = longs[key]
        want = tr.units if tr.units > _EPS else None
        tr.units_matched = _consume(_take(queue, want), "no_date")
        tr.status, tr.reason = "left_out", "no_date"
        return

    if kind in (_OPEN_LONG, _OPEN_SHORT, _CLOSE_LONG, _CLOSE_SHORT):
        if tr.units <= _EPS:
            tr.status, tr.reason = "left_out", "no_units"
            return
        if tr.price is None:
            tr.status, tr.reason = "left_out", "no_price"
            return

    if kind == _OPEN_LONG:
        _open(tr, longs)
    elif kind == _OPEN_SHORT:
        _open(tr, shorts)
    elif kind == _CLOSE_LONG:
        pieces = _take(longs[key], tr.units)
        _settle_closing(tr, *_close(tr, pieces, close_price=tr.price, short=False, rec=rec))
    elif kind == _CLOSE_SHORT:
        pieces = _take(shorts[key], tr.units)
        _settle_closing(tr, *_close(tr, pieces, close_price=tr.price, short=True, rec=rec))
    elif kind == _TRANSFER_IN:
        if tr.units <= _EPS:
            tr.status, tr.reason = "left_out", "no_units"
            return
        _open(tr, longs, no_basis=True)
    elif kind == _TRANSFER_OUT:
        if tr.units <= _EPS:
            tr.status, tr.reason = "left_out", "no_units"
            return
        tr.units_matched = _consume(_take(longs[key], tr.units), "transferred_out")
        tr.status, tr.reason = "left_out", "transferred_out"
    elif kind == _EXPIRE:
        if not tr.is_option:
            tr.status, tr.reason = "left_out", "unknown_instrument"
            return
        want = tr.units if tr.units > _EPS else None
        short = not longs[key] and bool(shorts[key])
        pieces = _take(shorts[key] if short else longs[key], want)
        priced, no_basis = _close(tr, pieces, close_price=0.0, short=short, rec=rec)
        _settle_closing(tr, priced, no_basis)
    elif kind in (_EXERCISE, _ASSIGN):
        if not tr.is_option:
            tr.status, tr.reason = "left_out", "unknown_instrument"
            return
        want = tr.units if tr.units > _EPS else None
        first, second = (longs, shorts) if kind == _EXERCISE else (shorts, longs)
        queue = first[key] if first[key] else second[key]
        tr.units_matched = _consume(_take(queue, want), "exercised_or_assigned")
        tr.status, tr.reason = "left_out", "exercised_or_assigned"


# ── coverage over a range ───────────────────────────────────────────────────


def _in_range(when: Optional[date], start: Optional[date], end: Optional[date]) -> bool:
    """Undated rows belong to every range: they cannot be placed, and leaving
    them out of one would make them vanish."""
    if when is None:
        return True
    if start is not None and when < start:
        return False
    if end is not None and when > end:
        return False
    return True


@dataclass
class Coverage:
    """What a range's figures rest on. counted + still_open + left_out ==
    trades_read, always."""
    trades_read: int = 0
    counted: int = 0
    still_open: int = 0
    left_out: int = 0
    left_out_by_reason: Dict[str, int] = field(default_factory=dict)
    # Counted closing rows where some units had no purchase to match.
    partly_matched: int = 0
    other_rows: int = 0
    option_rows: int = 0
    # Option rows with no open/close marker whose side was read from what was
    # open (settled with the planner): counted so the guess is visible.
    side_inferred: int = 0
    history_start: Optional[date] = None


def rows_in_range(
    record: TradeRecord, start: Optional[date] = None, end: Optional[date] = None,
) -> List[TradeRow]:
    return [r for r in record.rows if _in_range(r.when, start, end)]


def coverage_of(
    record: TradeRecord, start: Optional[date] = None, end: Optional[date] = None,
) -> Coverage:
    cov = Coverage(history_start=record.history_start)
    for r in rows_in_range(record, start, end):
        cov.trades_read += 1
        if r.is_option:
            cov.option_rows += 1
        if r.kind in (_BUY_AUTO, _SELL_AUTO):
            cov.side_inferred += 1
        if r.status == "counted":
            cov.counted += 1
            if r.resolved in (_CLOSE_LONG, _CLOSE_SHORT) and r.units_matched < r.units - 1e-6:
                cov.partly_matched += 1
        elif r.status == "open":
            cov.still_open += 1
        else:
            cov.left_out += 1
            reason = r.reason or "unknown_instrument"
            cov.left_out_by_reason[reason] = cov.left_out_by_reason.get(reason, 0) + 1
    cov.other_rows = sum(
        1 for a in record.other_rows if _in_range(_parse_date(a.get("trade_date")), start, end)
    )
    return cov


# ── the summary a user reads ────────────────────────────────────────────────


@dataclass
class SymbolSummary:
    symbol: str
    trades: int = 0            # completed round-trips
    buys: int = 0
    sells: int = 0
    units_bought: float = 0.0
    gross_bought: float = 0.0  # dollars committed, for "where the money went"
    realised_pnl: float = 0.0
    wins: int = 0
    holding_days: List[int] = field(default_factory=list)
    # The contract's parts when `symbol` is an option contract (H1b), so a
    # surface can write "AAPL $150 call, Jan 16, 2026" instead of the ticker.
    option: Optional[Dict[str, Any]] = None

    @property
    def avg_holding_days(self) -> Optional[float]:
        return (sum(self.holding_days) / len(self.holding_days)
                if self.holding_days else None)

    @property
    def win_rate(self) -> Optional[float]:
        return (self.wins / self.trades) if self.trades else None


@dataclass
class TradingBehavior:
    """The summary a user reads. Every field is a count of what they did."""

    # scope
    window_start: Optional[date] = None
    window_end: Optional[date] = None
    total_buys: int = 0
    total_sells: int = 0
    symbols_traded: int = 0

    # completed decisions
    round_trips: int = 0
    realised_pnl: float = 0.0
    fees_paid: float = 0.0
    wins: int = 0
    losses: int = 0
    avg_win: Optional[float] = None
    avg_loss: Optional[float] = None       # positive magnitude
    largest_win: Optional[float] = None
    largest_loss: Optional[float] = None

    # holding periods — where the disposition effect shows up
    avg_holding_days: Optional[float] = None
    median_holding_days: Optional[float] = None
    avg_holding_days_winners: Optional[float] = None
    avg_holding_days_losers: Optional[float] = None

    # concentration
    top_symbols_by_trades: List[SymbolSummary] = field(default_factory=list)
    top_symbols_by_pnl: List[SymbolSummary] = field(default_factory=list)
    worst_symbols_by_pnl: List[SymbolSummary] = field(default_factory=list)

    # honesty about the window
    unmatched_sells: int = 0
    unmatched_sell_symbols: List[str] = field(default_factory=list)
    open_lots: int = 0

    # every trade's status, over the range (Slice H)
    coverage: Coverage = field(default_factory=Coverage)
    record: Optional[TradeRecord] = None

    @property
    def win_rate(self) -> Optional[float]:
        return (self.wins / self.round_trips) if self.round_trips else None

    @property
    def win_loss_ratio(self) -> Optional[float]:
        """How much is made when right, over how much is lost when wrong.

        The number that decides whether a method survives, and the one almost
        nobody knows about themselves. A 70% win rate with losers three times
        the size of winners loses money.
        """
        if not self.avg_win or not self.avg_loss:
            return None
        return self.avg_win / self.avg_loss

    @property
    def holds_losers_longer(self) -> Optional[bool]:
        """The disposition effect, as a yes or no.

        None when either side has no completed trades — a two-trade history
        cannot support the claim, and asserting it anyway would be the kind
        of confident nonsense this module exists to avoid.
        """
        w, l = self.avg_holding_days_winners, self.avg_holding_days_losers
        if w is None or l is None:
            return None
        return l > w


def _option_parts(r: "TradeRow") -> Dict[str, Any]:
    """A contract's parts from one of its rows, for a summary to carry."""
    raw = r.row
    return {
        "ticker": r.instrument, "kind": raw.get("option_kind"),
        "strike": _num(raw.get("strike")), "expiry": raw.get("expiry"),
        "underlying": raw.get("underlying"), "is_mini": bool(raw.get("is_mini_option")),
    }


def _median(values: List[int]) -> Optional[float]:
    if not values:
        return None
    ordered = sorted(values)
    mid = len(ordered) // 2
    if len(ordered) % 2:
        return float(ordered[mid])
    return (ordered[mid - 1] + ordered[mid]) / 2.0


def summarize(
    activities: List[Dict[str, Any]], *, top_n: int = 5,
    start: Optional[date] = None, end: Optional[date] = None,
    excluded_rows: Optional[Iterable[Tuple[Dict[str, Any], str]]] = None,
    as_of: Optional[date] = None,
) -> TradingBehavior:
    """Turn a transaction log into a description of how someone trades.

    Matching runs over EVERYTHING given (R59): the range only chooses what is
    reported — round trips whose closing trade falls in it, and the buys and
    sales dated in it. `activities` are dicts as `snaptrade_service` produces
    them (or plain dicts in tests).
    """
    record = read_record(activities, excluded_rows=excluded_rows, as_of=as_of)
    return summarize_record(record, top_n=top_n, start=start, end=end)


def summarize_record(
    record: TradeRecord, *, top_n: int = 5,
    start: Optional[date] = None, end: Optional[date] = None,
) -> TradingBehavior:
    out = TradingBehavior(record=record)
    out.coverage = coverage_of(record, start, end)
    out.open_lots = record.open_lots

    rows = rows_in_range(record, start, end)
    by_symbol: Dict[str, SymbolSummary] = {}
    unmatched: List[str] = []
    dates: List[date] = []

    for r in rows:
        out.fees_paid += r.fee
        if r.when is not None:
            dates.append(r.when)
        side = r.side
        if side not in ("bought", "sold") or not r.instrument:
            continue
        s = by_symbol.setdefault(r.instrument, SymbolSummary(symbol=r.instrument))
        if r.is_option and s.option is None:
            s.option = _option_parts(r)
        if side == "bought":
            s.buys += 1
            s.units_bought += r.units
            if r.price is not None:
                s.gross_bought += r.units * r.price * r.multiplier
        else:
            s.sells += 1
        if (r.resolved in (_CLOSE_LONG, _CLOSE_SHORT) and r.price is not None
                and r.units > _EPS and r.units_matched < r.units - 1e-6):
            # Sold more than we saw bought: almost always a position opened
            # before the broker's history starts. Named, never given a basis.
            out.unmatched_sells += 1
            if r.instrument not in unmatched:
                unmatched.append(r.instrument)

    if dates:
        out.window_start, out.window_end = min(dates), max(dates)

    out.total_buys = sum(s.buys for s in by_symbol.values())
    out.total_sells = sum(s.sells for s in by_symbol.values())
    out.symbols_traded = len(by_symbol)
    out.unmatched_sell_symbols = unmatched

    trips = [rt for rt in record.round_trips if _in_range(rt.closed, start, end)]
    contract_rows = {r.instrument: r for r in record.rows if r.is_option}
    for rt in trips:
        s = by_symbol.setdefault(rt.symbol, SymbolSummary(symbol=rt.symbol))
        # A contract whose only row in the range is its expiry gets its summary
        # here, not in the loop above: its parts must still ride with it.
        if rt.is_option and s.option is None and rt.symbol in contract_rows:
            s.option = _option_parts(contract_rows[rt.symbol])
        s.trades += 1
        s.realised_pnl += rt.pnl
        if rt.is_win:
            s.wins += 1
        if rt.holding_days is not None:
            s.holding_days.append(rt.holding_days)

    out.round_trips = len(trips)
    out.realised_pnl = sum(rt.pnl for rt in trips)

    wins = [rt for rt in trips if rt.is_win]
    losses = [rt for rt in trips if not rt.is_win]
    out.wins, out.losses = len(wins), len(losses)
    if wins:
        out.avg_win = sum(rt.pnl for rt in wins) / len(wins)
        out.largest_win = max(rt.pnl for rt in wins)
    if losses:
        out.avg_loss = abs(sum(rt.pnl for rt in losses) / len(losses))
        out.largest_loss = min(rt.pnl for rt in losses)

    held = [rt.holding_days for rt in trips if rt.holding_days is not None]
    if held:
        out.avg_holding_days = sum(held) / len(held)
        out.median_holding_days = _median(held)
    held_w = [rt.holding_days for rt in wins if rt.holding_days is not None]
    held_l = [rt.holding_days for rt in losses if rt.holding_days is not None]
    if held_w:
        out.avg_holding_days_winners = sum(held_w) / len(held_w)
    if held_l:
        out.avg_holding_days_losers = sum(held_l) / len(held_l)

    ranked = list(by_symbol.values())
    out.top_symbols_by_trades = sorted(
        ranked, key=lambda s: (s.buys + s.sells), reverse=True,
    )[:top_n]
    with_pnl = [s for s in ranked if s.trades]
    out.top_symbols_by_pnl = sorted(
        with_pnl, key=lambda s: s.realised_pnl, reverse=True,
    )[:top_n]
    out.worst_symbols_by_pnl = sorted(
        with_pnl, key=lambda s: s.realised_pnl,
    )[:top_n]

    return out
