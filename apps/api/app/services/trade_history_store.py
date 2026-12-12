"""The broker's whole activity history, read once per user and kept an hour.

Revamp Slice H, R59 and R65. "Your trading" asks for three ranges, the timing
view, and the trade list; before this each one went to the broker on its own,
and each range sent the range to the broker — which is why a sale in a
one-month view of shares bought a year ago had nothing to match.

Now the WHOLE history is read once and every route reads from here. The range
only chooses what is reported. Switching range within the hour sends nothing
to the broker.

Follows `routes/mirror.py`'s `_CACHE`: in process, one hour, bounded. The
routes that read it are `def` (worker threads), so the lock is a THREADING
lock, never an asyncio one (apps/api/CLAUDE.md trap 22). One lock per user,
so the screen's parallel requests on open make ONE broker read, not four.

Dropped when the user starts linking a broker (`POST /connect`) and when
`/status` sees a different number of accounts than this read had.
"""

from __future__ import annotations

import logging
import threading
import time
from collections import OrderedDict
from dataclasses import dataclass, field
from datetime import datetime, timezone
from typing import Any, Callable, Dict, List, Optional, Tuple

from sqlalchemy.orm import Session

from app.services import snaptrade_service as st

_log = logging.getLogger("livermore.trade_history")

TTL_SECONDS = 60 * 60
MAX_USERS = 256

_STORE: "OrderedDict[str, Tuple[float, HistoryRead]]" = OrderedDict()
_GUARD = threading.Lock()
_USER_LOCKS: Dict[str, threading.Lock] = {}


@dataclass
class HistoryRead:
    """One read of the broker's history, as every route sees it."""
    rows: List[Dict[str, Any]]                 # `vars(BrokerActivity)`, each with `_row`
    accounts_read: int
    unread: List[st.UnreadAccount] = field(default_factory=list)
    fetched_at: datetime = field(default_factory=lambda: datetime.now(timezone.utc))
    read_seconds: float = 0.0

    @property
    def accounts_total(self) -> int:
        return self.accounts_read + len(self.unread)


def _now() -> float:
    # Its own clock, so tests can move it without freezing the event loop's.
    return time.time()


def _lock_for(user_id: str) -> threading.Lock:
    with _GUARD:
        lock = _USER_LOCKS.get(user_id)
        if lock is None:
            lock = threading.Lock()
            _USER_LOCKS[user_id] = lock
            while len(_USER_LOCKS) > MAX_USERS * 2:
                _USER_LOCKS.pop(next(iter(_USER_LOCKS)))
        return lock


def peek(user_id: str) -> Optional[HistoryRead]:
    """The stored read, if one is still fresh. Never calls the broker."""
    with _GUARD:
        entry = _STORE.get(user_id)
        if entry is None:
            return None
        stamp, read = entry
        if _now() - stamp > TTL_SECONDS:
            _STORE.pop(user_id, None)
            return None
        _STORE.move_to_end(user_id)
        return read


def get(
    db: Session, user_id: str, *,
    reader: Optional[Callable[..., st.ActivityHistory]] = None,
) -> HistoryRead:
    """The user's history: the stored read when fresh, else one broker read.

    Raises what `read_activity_history` raises (`SnapTradeNotConfigured`,
    `SnapTradeReadFailed`); a failed read is never stored.
    """
    found = peek(user_id)
    if found is not None:
        return found
    with _lock_for(user_id):
        found = peek(user_id)            # another request may have just read it
        if found is not None:
            return found
        started = time.monotonic()
        history = (reader or st.read_activity_history)(db, user_id)
        rows = []
        for i, activity in enumerate(history.activities):
            row = dict(vars(activity))
            row["_row"] = i
            rows.append(row)
        read = HistoryRead(
            rows=rows,
            accounts_read=history.accounts_read,
            unread=list(history.unread),
            read_seconds=time.monotonic() - started,
        )
        _log.info(
            "trade_history: read user=%s rows=%d accounts=%d unread=%d in %.2fs",
            user_id, len(rows), history.accounts_read, len(history.unread),
            read.read_seconds,
        )
        with _GUARD:
            _STORE[user_id] = (_now(), read)
            _STORE.move_to_end(user_id)
            while len(_STORE) > MAX_USERS:
                _STORE.popitem(last=False)
        return read


def drop(user_id: str) -> None:
    with _GUARD:
        _STORE.pop(user_id, None)


def clear() -> None:
    with _GUARD:
        _STORE.clear()
        _USER_LOCKS.clear()
