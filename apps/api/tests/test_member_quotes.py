"""Revamp E2c: the movers' member quotes, one set, fetched gently.

Clock: Monday 2026-12-07, 10:00 New York (a session is open), or Sunday
2026-12-06 noon (closed; the latest session is Friday Dec 4).
"""
from __future__ import annotations

import asyncio
from datetime import datetime, timedelta, timezone

from app.services.member_quotes import MemberQuotes, latest_session, session_open

MON_10AM = datetime(2026, 12, 7, 15, 0, tzinfo=timezone.utc)
SUN_NOON = datetime(2026, 12, 6, 17, 0, tzinfo=timezone.utc)
FRI_CLOSE = datetime(2026, 12, 4, 21, 0, tzinfo=timezone.utc)


class Clock:
    def __init__(self, now):
        self.now = now

    def __call__(self):
        return self.now


class Provider:
    """FMP's path batch: one call per chunk; symbols it doesn't know are
    simply left out (no per-symbol calls)."""

    def __init__(self, stamp: datetime, delay: float = 0.0, dead=(), fail=None):
        self.stamp, self.delay, self.dead, self.fail, self.calls = stamp, delay, set(dead), fail, 0

    async def __call__(self, symbols):
        self.calls += 1
        if self.delay:
            await asyncio.sleep(self.delay)
        if self.fail:
            raise self.fail
        return [{"symbol": s, "price": 100.0, "change": 1.0, "changesPercentage": 1.01,
                 "marketCap": 5e10, "timestamp": self.stamp.timestamp()} for s in symbols if s not in self.dead]


MEMBERS = [f"S{i:03d}" for i in range(250)]


def run(coro):
    return asyncio.run(coro)


def test_sessions() -> None:
    assert session_open(MON_10AM) and not session_open(SUN_NOON)
    assert latest_session(SUN_NOON).isoformat() == "2026-12-04"
    assert latest_session(MON_10AM).isoformat() == "2026-12-07"


def test_one_set_in_three_provider_calls_and_no_per_symbol_calls() -> None:
    provider = Provider(MON_10AM - timedelta(minutes=1), dead=["S001", "S002"])
    quotes = MemberQuotes(fetch_chunk=provider, now=Clock(MON_10AM))
    snap = run(quotes.snapshot(MEMBERS, wait=2))
    assert snap.current and not snap.pending
    assert provider.calls == 3                       # 250 symbols, 100 a call
    assert len(snap.quotes) == 248 and "S001" not in snap.quotes


def test_two_requests_at_once_start_one_fetch() -> None:
    provider = Provider(MON_10AM - timedelta(minutes=1), delay=0.05)
    quotes = MemberQuotes(fetch_chunk=provider, now=Clock(MON_10AM))

    async def both():
        return await asyncio.gather(quotes.snapshot(MEMBERS, 2), quotes.snapshot(MEMBERS, 2))

    a, b = run(both())
    assert a.current and b.current
    assert provider.calls == 3


def test_a_current_set_costs_no_provider_call() -> None:
    clock = Clock(MON_10AM)
    provider = Provider(MON_10AM - timedelta(minutes=1))
    quotes = MemberQuotes(fetch_chunk=provider, now=clock)
    run(quotes.snapshot(MEMBERS, 2))
    clock.now += timedelta(seconds=30)
    snap = run(quotes.snapshot(MEMBERS, 2))
    assert snap.current and provider.calls == 3


def test_a_set_past_its_minute_is_served_and_refreshed_once() -> None:
    clock = Clock(MON_10AM)
    provider = Provider(MON_10AM, delay=0.05)
    quotes = MemberQuotes(fetch_chunk=provider, now=clock)
    run(quotes.snapshot(MEMBERS, 2))
    first = quotes._set.fetched_at
    clock.now += timedelta(seconds=90)               # due, still current (under five minutes)

    async def two_then_wait():
        a = await quotes.snapshot(MEMBERS, 2)
        b = await quotes.snapshot(MEMBERS, 2)
        await asyncio.sleep(0.3)                     # let the refresh behind finish
        return a, b

    a, b = run(two_then_wait())
    assert a.current and b.current and a.fetched_at == first   # answered at once from the old set
    assert provider.calls == 6                       # one refresh, not two
    assert quotes._set.fetched_at == clock.now


def test_a_set_over_five_minutes_old_in_a_session_is_not_the_latest_price() -> None:
    clock = Clock(MON_10AM)
    provider = Provider(MON_10AM)
    quotes = MemberQuotes(fetch_chunk=provider, now=clock)
    run(quotes.snapshot(MEMBERS, 2))
    clock.now += timedelta(minutes=6)
    assert not quotes.is_current(quotes._set, clock.now)
    snap = run(quotes.snapshot(MEMBERS, 2))         # refreshed and waited for
    assert snap.current and provider.calls == 6


def test_closed_market_cadence() -> None:
    clock = Clock(SUN_NOON)
    provider = Provider(FRI_CLOSE)                  # Friday's closing quotes
    quotes = MemberQuotes(fetch_chunk=provider, now=clock)
    assert run(quotes.snapshot(MEMBERS, 2)).current
    clock.now += timedelta(minutes=10)
    assert run(quotes.snapshot(MEMBERS, 2)).current and provider.calls == 3   # not every 30 s
    clock.now += timedelta(minutes=25)              # 35 minutes: due

    async def then_wait():
        snap = await quotes.snapshot(MEMBERS, 2)
        await asyncio.sleep(0.05)
        return snap

    assert run(then_wait()).current and provider.calls == 6


def test_a_set_that_isnt_current_and_isnt_due_starts_no_fetch() -> None:
    # 9:31 on Monday: the set fetched at 9:30:30 still carries Friday's stamps.
    clock = Clock(datetime(2026, 12, 7, 14, 30, 30, tzinfo=timezone.utc))
    provider = Provider(FRI_CLOSE)
    quotes = MemberQuotes(fetch_chunk=provider, now=clock)
    first = run(quotes.snapshot(MEMBERS, 2))
    assert not first.current and provider.calls == 3
    clock.now += timedelta(seconds=30)
    snap = run(quotes.snapshot(MEMBERS, 2))
    assert not snap.current and not snap.pending and provider.calls == 3


def test_a_cold_start_waits_only_the_bound_and_says_prices_are_coming() -> None:
    provider = Provider(MON_10AM, delay=0.5)
    quotes = MemberQuotes(fetch_chunk=provider, now=Clock(MON_10AM))

    async def cold_then_later():
        started = asyncio.get_running_loop().time()
        snap = await quotes.snapshot(MEMBERS, 0.05)
        waited = asyncio.get_running_loop().time() - started
        await asyncio.sleep(1.6)                     # the fetch finishes behind
        later = await quotes.snapshot(MEMBERS, 0.05)
        return snap, waited, later

    snap, waited, later = run(cold_then_later())
    assert snap.quotes is None and snap.pending and not snap.current
    assert waited < 0.3
    assert later.current and provider.calls == 3


def test_a_rate_limit_stops_the_remaining_chunks() -> None:
    class FMPRateLimitError(Exception):
        pass

    provider = Provider(MON_10AM, fail=FMPRateLimitError("limit"))
    quotes = MemberQuotes(fetch_chunk=provider, now=Clock(MON_10AM))
    snap = run(quotes.snapshot(MEMBERS, 2))
    assert provider.calls == 1
    assert snap.quotes is None and not snap.current and not snap.pending


def test_a_failed_fetch_is_not_retried_by_the_next_request() -> None:
    # Production after #423: the path batch answered 404 for every chunk, no
    # set was kept, and every request tried again: six failing calls each.
    clock = Clock(SUN_NOON)
    provider = Provider(FRI_CLOSE, fail=RuntimeError("404"))
    quotes = MemberQuotes(fetch_chunk=provider, now=clock)
    first = run(quotes.snapshot(MEMBERS, 2))
    assert first.quotes is None and not first.pending and provider.calls == 3
    for _ in range(5):
        clock.now += timedelta(seconds=10)
        snap = run(quotes.snapshot(MEMBERS, 2))
        assert snap.quotes is None and not snap.current and not snap.pending
    assert provider.calls == 3                       # nothing retried inside the cadence
    clock.now += timedelta(minutes=30)               # the closed-market cadence has passed
    run(quotes.snapshot(MEMBERS, 2))
    assert provider.calls == 6


def test_in_a_session_a_failed_fetch_waits_a_minute() -> None:
    clock = Clock(MON_10AM)
    provider = Provider(MON_10AM, fail=RuntimeError("404"))
    quotes = MemberQuotes(fetch_chunk=provider, now=clock)
    run(quotes.snapshot(MEMBERS, 2))
    clock.now += timedelta(seconds=59)
    run(quotes.snapshot(MEMBERS, 2))
    assert provider.calls == 3
    clock.now += timedelta(seconds=2)
    run(quotes.snapshot(MEMBERS, 2))
    assert provider.calls == 6
