"""The weighted price signals, as the app computes them (revamp B3).

A port of the iOS app's arithmetic, line for line:

  apps/ios/LivermoreKit/Sources/LivermoreKit/Research/TechnicalRead.swift
      `init?(closes:benchmark:)`, `rsiAverages`, `rsi(gain:loss:)`
  apps/ios/LivermoreKit/Sources/LivermoreKit/Research/SignalHorizon.swift
      `weightedIDs`, `HorizonRead`

The device is the reference. `tests/test_technical_read_parity.py` checks this
against `signal_parity_expected.json`, which the app's own test writes from the
same prices; a difference is a bug here, not a second opinion.

Only what the trade monitor needs: each signal's id, its unformatted number
and which way it leans. The words the app shows are the app's.

Closes are (date, adjusted close) pairs, oldest first, as the app reads
`GET /api/data/daily/{symbol}`. Like the app, the history should start six
years back: the RSI is seeded from the first 14 changes it is given, so a
different start gives a (slightly) different RSI.
"""
from __future__ import annotations

import math
from dataclasses import dataclass
from datetime import date
from typing import Dict, List, Optional, Sequence, Tuple

TRADING_DAYS_PER_YEAR = 252
QUARTER = 63
WEEK = 5
RSI_PERIOD = 14

UP, DOWN, NEUTRAL = "up", "down", "neutral"

# SignalHorizon.weightedIDs.
WEIGHTED: Dict[str, Tuple[str, ...]] = {
    "short": ("trend20", "move5", "rsi"),
    "long": ("trend200", "cross", "relative"),
}

# The Price tab's title for each signal, for messages.
TITLES: Dict[str, str] = {
    "trend20": "Price against the 20-day average",
    "trend50": "Price against the 50-day average",
    "trend200": "Price against the 200-day average",
    "cross": "50-day against 200-day",
    "momentum": "Three-month momentum",
    "relative": "Against the market",
    "range": "52-week range",
    "move5": "Five-day move",
    "rsi": "How stretched · RSI",
}

Close = Tuple[date, float]


@dataclass(frozen=True)
class Signal:
    id: str
    # A fraction for the averages, moves, cross and range position; a
    # fraction of a point for `relative`; 0–100 for the RSI.
    number: float
    lean: str

    def shown(self) -> str:
        """The value as the Price tab shows it."""
        if self.id == "rsi":
            return f"{self.number:.0f}"
        if self.id == "relative":
            return f"{self.number * 100:+.1f} pts"
        if self.id == "range":
            return f"{int(_round_half_away(self.number * 100))}%"
        return f"{self.number * 100:+.1f}%"


@dataclass(frozen=True)
class Read:
    as_of: date
    price: float
    # TechnicalRead.allSignals: the short three, then the six.
    signals: List[Signal]

    def signal(self, signal_id: str) -> Optional[Signal]:
        return next((s for s in self.signals if s.id == signal_id), None)

    def weighted(self, horizon: str) -> List[Signal]:
        """Up to three; a signal the history cannot support is absent."""
        return [s for s in (self.signal(i) for i in WEIGHTED[horizon]) if s is not None]

    def counts(self, horizon: str) -> Tuple[int, int]:
        """(up, down) among the weighted signals."""
        weighted = self.weighted(horizon)
        return sum(s.lean == UP for s in weighted), sum(s.lean == DOWN for s in weighted)


def _round_half_away(value: float) -> float:
    # Swift's `rounded()` rounds half away from zero; Python's round() does not.
    return math.floor(value + 0.5) if value >= 0 else math.ceil(value - 0.5)


def rsi_from(gain: float, loss: float) -> float:
    if loss == 0:
        return 50.0 if gain == 0 else 100.0
    return 100 - 100 / (1 + gain / loss)


def rsi_averages(prices: Sequence[float], period: int = RSI_PERIOD) -> List[Optional[Tuple[float, float]]]:
    """Wilder's smoothed average gain and loss for each day; None until
    `period` changes have been seen."""
    if len(prices) <= period:
        return [None] * len(prices)
    result: List[Optional[Tuple[float, float]]] = [None] * period
    gain = loss = 0.0
    for index in range(1, period + 1):
        change = prices[index] - prices[index - 1]
        if change > 0:
            gain += change
        else:
            loss -= change
    gain /= period
    loss /= period
    result.append((gain, loss))
    for index in range(period + 1, len(prices)):
        change = prices[index] - prices[index - 1]
        gain = (gain * (period - 1) + max(change, 0.0)) / period
        loss = (loss * (period - 1) + max(-change, 0.0)) / period
        result.append((gain, loss))
    return result


def technical_read(closes: Sequence[Close], benchmark: Sequence[Close] = ()) -> Optional[Read]:
    """TechnicalRead(closes:benchmark:). None under 50 positive closes."""
    bars = [(d, c) for d, c in closes if c > 0]
    if len(bars) < 50:
        return None
    prices = [c for _, c in bars]
    last_date, price = bars[-1]
    last_index = len(prices) - 1

    prefix = [0.0]
    for value in prices:
        prefix.append(prefix[-1] + value)

    def average(window: int, end: int) -> Optional[float]:
        if end + 1 < window:
            return None
        return (prefix[end + 1] - prefix[end + 1 - window]) / window

    ma50 = average(50, last_index)
    ma200 = average(200, last_index)
    year = prices[-TRADING_DAYS_PER_YEAR:]
    high52, low52 = max(year), min(year)
    position = (price - low52) / (high52 - low52) if high52 > low52 else 0.5

    signals: List[Signal] = []

    def against_average(signal_id: str, avg: Optional[float]) -> Optional[Signal]:
        if avg is None or avg <= 0:
            return None
        gap = price / avg - 1
        lean = UP if gap > 0.01 else DOWN if gap < -0.01 else NEUTRAL
        return Signal(signal_id, gap, lean)

    for sig in (against_average("trend200", ma200), against_average("trend50", ma50)):
        if sig is not None:
            signals.append(sig)

    if ma50 is not None and ma200 is not None:
        signals.append(Signal("cross", ma50 / ma200 - 1, UP if ma50 > ma200 else DOWN))

    if len(prices) > QUARTER:
        then = prices[last_index - QUARTER]
        change = price / then - 1
        signals.append(Signal("momentum", change, UP if change > 0.05 else DOWN if change < -0.05 else NEUTRAL))

        start = bars[last_index - QUARTER][0]
        market = [(d, c) for d, c in benchmark if c > 0]
        base = next((m for m in reversed(market) if m[0] <= start), None)
        now = next((m for m in reversed(market) if m[0] <= last_date), None)
        if base is not None and now is not None and now[0] > base[0]:
            excess = change - (now[1] / base[1] - 1)
            signals.append(Signal("relative", excess, UP if excess > 0.03 else DOWN if excess < -0.03 else NEUTRAL))

    if len(bars) >= 120:
        signals.append(Signal("range", position, UP if position >= 0.7 else DOWN if position <= 0.3 else NEUTRAL))

    strength = rsi_averages(prices)[-1]
    rsi = rsi_from(*strength) if strength is not None else None

    short: List[Signal] = []
    sig20 = against_average("trend20", average(20, last_index))
    if sig20 is not None:
        short.append(sig20)
    if len(prices) > WEEK:
        then = prices[last_index - WEEK]
        change = price / then - 1
        short.append(Signal("move5", change, UP if change > 0.02 else DOWN if change < -0.02 else NEUTRAL))
    if rsi is not None:
        short.append(Signal("rsi", rsi, UP if rsi > 70 else DOWN if rsi < 30 else NEUTRAL))

    return Read(as_of=last_date, price=price, signals=short + signals)
