"""Live quotes for the movers' members, kept as one set (revamp E2c).

The movers' live end needs a quote for each of the 522 members. Asking the
shared quote cache for all of them on every request failed in production
(2026-12-06): from cold the quotes took longer than the 2 s the route waits,
so the route nearly always answered from stored closes; the shared cache
expires every 30 s, so it was cold again half a minute later; and
`FMPClient.get_quotes_batch` asks for every symbol a batch leaves out one by
one, so the ~38 members that no longer trade cost ~38 single calls on every
refresh, into the provider's rate limit ("^GSPC warmup failed ...
FMPRateLimitError").

So the members get their own set:

* Fetched with FMP's path batch only (`/quote/SYM1,...,SYM100`), one chunk
  at a time (trap 15): six calls for 522 symbols, and no per-symbol calls.
  A member the batch leaves out simply has no current price.
* One fetch at a time, shared by every request that wants it.
* Refreshed at most once a minute while the market is open and once every
  30 minutes when it is closed (a closed market's quotes don't change).
* A request is answered at once from the set it has when the set is current:
  from today's session and at most five minutes old while the session runs,
  or from the latest session when the market is closed. It refreshes behind.
* With no set at all (the first request after a deploy), a request waits at
  most a bounded time for the first fetch.

The Market Pulse warmup can't stand in: it computes its base from stored
daily bars and never fetches quotes (trap 22 keeps it away from the quote
service), and its live overlay is fetched only when someone opens Market
Pulse, for five minutes.

Every refresh logs at INFO how many provider calls it made (trap 14).
"""
from __future__ import annotations

import asyncio
import logging
import time
from dataclasses import dataclass, field
from datetime import date, datetime, time as clock, timedelta, timezone
from typing import Awaitable, Callable, Dict, List, Optional, Sequence
from zoneinfo import ZoneInfo

from app.core.concurrency import SingleFlight
from app.services.live_quote_service import LiveQuote, _from_fmp_payload

_log = logging.getLogger("livermore.member_quotes")

ET = ZoneInfo("America/New_York")
CHUNK = 100
OPEN_EVERY = 60.0          # seconds between refreshes while the market is open
CLOSED_EVERY = 1800.0      # and while it is closed
OPEN_MAX_AGE = 300.0       # a set older than this isn't "the latest price" during a session


def session_open(now: datetime) -> bool:
    """A regular session is under way: a weekday, 9:30 to 16:00 New York.
    Holidays aren't known here; on one the set is simply refreshed more often."""
    et = now.astimezone(ET)
    return et.weekday() < 5 and clock(9, 30) <= et.time() < clock(16, 0)


def latest_session(now: datetime) -> date:
    """The session the latest prices belong to: today once it has opened,
    otherwise the last weekday."""
    et = now.astimezone(ET)
    day = et.date()
    if et.weekday() < 5 and et.time() >= clock(9, 30):
        return day
    day -= timedelta(days=1)
    while day.weekday() >= 5:
        day -= timedelta(days=1)
    return day


@dataclass
class QuoteSet:
    quotes: Dict[str, LiveQuote]
    fetched_at: datetime            # when the provider answered
    calls: int = 0                  # provider calls it took


@dataclass
class Snapshot:
    """What a request gets: the set (or none), whether it is current enough
    to be the latest price, and whether a first fetch is still on its way."""
    quotes: Optional[Dict[str, LiveQuote]]
    fetched_at: Optional[datetime]
    current: bool
    pending: bool = False
    warnings: List[str] = field(default_factory=list)


Fetch = Callable[[List[str]], Awaitable[List[dict]]]


class MemberQuotes:
    def __init__(
        self,
        fetch_chunk: Optional[Fetch] = None,
        now: Callable[[], datetime] = lambda: datetime.now(timezone.utc),
    ) -> None:
        self._fetch_chunk = fetch_chunk
        self._now = now
        self._set: Optional[QuoteSet] = None
        # When a fetch last started, whether or not it worked. The cadence is
        # timed from here, so a failed fetch isn't retried by the next request
        # (production, 2026-12-06: every request made six failing calls).
        self._last_attempt: Optional[datetime] = None
        self._flight = SingleFlight()
        self.provider_calls = 0     # every call since start, for the logs and tests

    def _chunk_fetcher(self) -> Fetch:
        if self._fetch_chunk is None:
            from app.services.fmp_client import FMPClient

            client = FMPClient()
            self._fetch_chunk = client._get_quote_batch_path
        return self._fetch_chunk

    # ── when ────────────────────────────────────────────────────────────────

    def is_current(self, s: QuoteSet, now: datetime) -> bool:
        """The set can be ranked as the latest price."""
        newest = self._newest_session(s)
        if newest is None:
            return False
        if session_open(now):
            age = (now - s.fetched_at).total_seconds()
            return newest == now.astimezone(ET).date() and age <= OPEN_MAX_AGE
        return newest >= latest_session(now)

    def is_due(self, s: Optional[QuoteSet], now: datetime) -> bool:
        """A fetch may start: the cadence has passed since the last attempt
        (and since the set, when there is one)."""
        every = OPEN_EVERY if session_open(now) else CLOSED_EVERY
        last = max((t for t in (self._last_attempt, s.fetched_at if s else None) if t is not None), default=None)
        return last is None or (now - last).total_seconds() >= every

    @staticmethod
    def _newest_session(s: QuoteSet) -> Optional[date]:
        stamps = [q.as_of for q in s.quotes.values() if q.as_of]
        if not stamps:
            return None
        # The session most quotes share is what the set is "from"; a few
        # dead tickers carry old stamps.
        days: Dict[date, int] = {}
        for t in stamps:
            d = datetime.fromtimestamp(float(t), tz=timezone.utc).astimezone(ET).date()
            days[d] = days.get(d, 0) + 1
        return max(days, key=lambda d: (days[d], d))

    # ── fetching ────────────────────────────────────────────────────────────

    async def _fetch(self, members: Sequence[str]) -> QuoteSet:
        self._last_attempt = self._now()
        fetch = self._chunk_fetcher()
        started = time.monotonic()
        quotes: Dict[str, LiveQuote] = {}
        calls = 0
        failed = 0
        for i in range(0, len(members), CHUNK):
            chunk = list(members[i:i + CHUNK])
            calls += 1
            self.provider_calls += 1
            try:
                rows = await fetch(chunk)
            except Exception as exc:
                failed += 1
                # Type name only: an HTTP error's text carries the URL and the key.
                _log.info("member quotes: a chunk of %d failed (%s)", len(chunk), type(exc).__name__)
                if type(exc).__name__ == "FMPRateLimitError":
                    break
                continue
            fetched_at, checked_at = time.monotonic(), time.time()
            for row in rows or []:
                quote = _from_fmp_payload(row, fetched_at, checked_at)
                if quote is not None:
                    quotes[quote.symbol] = quote
        # A failing refresh is a WARNING: Railway doesn't show this logger's INFO lines.
        log = _log.warning if failed or not quotes else _log.info
        log("member quotes: asked %d symbols in %d provider calls (%d failed), got %d, %.2f s",
            len(members), calls, failed, len(quotes), time.monotonic() - started)
        if not quotes:
            raise RuntimeError("no member quotes")
        found = QuoteSet(quotes=quotes, fetched_at=self._now(), calls=calls)
        self._set = found
        return found

    def _start(self, members: Sequence[str]) -> "asyncio.Task[QuoteSet]":
        wanted = list(members)
        return self._flight.start("members", lambda: self._fetch(wanted))

    # ── what a request gets ─────────────────────────────────────────────────

    async def snapshot(self, members: Sequence[str], wait: float) -> Snapshot:
        """The set for a request. A current set is answered at once (and
        refreshed behind when due). A set that isn't current is refreshed
        when due and waited for at most `wait`; one that isn't due yet is
        answered as it is, marked not current, so no request ever starts a
        fetch the cadence doesn't allow. With no set, the first fetch is
        started (or joined) and waited for at most `wait`."""
        now = self._now()
        have = self._set
        due = self.is_due(have, now)
        if have is not None and self.is_current(have, now):
            if due:
                self._start(members)
            return Snapshot(have.quotes, have.fetched_at, current=True)
        if not due and not self._flight_running():
            # Tried within the cadence (or the set isn't due): answer with
            # what there is and start nothing, even after a failed attempt.
            return Snapshot(have.quotes if have else None, have.fetched_at if have else None, current=False)
        task = self._start(members)
        try:
            got = await asyncio.wait_for(asyncio.shield(task), wait)
            return Snapshot(got.quotes, got.fetched_at, current=self.is_current(got, self._now()))
        except Exception:  # the bound passed, or the fetch failed: answer with what there is
            have = self._set
            return Snapshot(have.quotes if have else None, have.fetched_at if have else None,
                            current=False, pending=self._flight_running())

    def _flight_running(self) -> bool:
        return self._flight.is_running("members")


member_quotes = MemberQuotes()
