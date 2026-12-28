"""What is unusual today about a stock's trend and indicators, against its
own history (Slice K4, "find the outlier").

For each indicator: how often the stock has been at least this extreme, in
how many separate earlier runs, the record, and what the price did after
those earlier runs beside what it did after any day. A reading is unusual
only when it is both rare by share of days AND reached in few separate runs:
a hand test on 2026-12-27 showed percentile alone leads with noise
(stochastic RSI at its limit was "100th percentile" on 205 earlier days in
43 runs; volume on a half-day session was "lowest 0.4%").

Read-only: stored bars only, no provider call, no model, no write, no
`ensure_history`. Everything is on the adjusted basis (`adjusted_ohlcv`,
#456/#457): prices on today's basis, volume in today's shares, so a split
is never a reading.

Thresholds (named so they can be argued with):
- UNUSUAL_SHARE 5%: at least this extreme on about one session a month or
  fewer;
- UNUSUAL_RUNS 12: and reached in no more than 12 separate earlier runs,
  about once every two years over a 25-year history. Share alone counts a
  long, persistent state many times; runs count it once;
- RUN_GAP 10 sessions: two stretches less than two weeks apart are one run;
- AT_LIMIT_SHARE 1%: a value that recurs exactly on more than 1% of days
  is an indicator sitting at its limit, not a rare reading;
- TOO_FEW_RUNS 5: fewer earlier runs than this and "what followed" is too
  few cases to say anything;
- MIN_YEARS 3 of stored bars, and WARMUP 260 sessions after the first bar
  are left out (the longest look-back, 252, plus a little).
"""
from __future__ import annotations

from dataclasses import dataclass, field
from datetime import date, datetime
from typing import Callable, Dict, List, Optional, Tuple

import re

import numpy as np
import pandas as pd
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.models.price_bar import PriceBar
from app.services.backtester import technical_signal_providers as tsp
from app.services.market_calendar import is_early_close

UNUSUAL_SHARE = 0.05
UNUSUAL_RUNS = 12
RUN_GAP = 10
AT_LIMIT_SHARE = 0.01
TOO_FEW_RUNS = 5
MIN_YEARS = 3
WARMUP = 260
RECENT_RUNS_SHOWN = 5
FOLLOW = (20, 60)
LAST_UNUSUAL_LOOKBACK = 30
MAX_ITEMS = 3


# ── The candidates ───────────────────────────────────────────────────────────

@dataclass(frozen=True)
class Candidate:
    key: str
    label: str
    compute: Callable[[pd.DataFrame], pd.Series]
    volume_based: bool = False
    # Readings in one family say the same thing (a stock far below its
    # 200-day average is also far below its 50-day one, with a negative
    # oscillator): only the family's rarest is shown.
    family: str = ""
    # How the value reads in a sentence, and the words for its two sides.
    phrase: Callable[[float], str] = lambda v: f"{v:.1f}"
    high_word: str = "high"
    low_word: str = "low"


def _pct(v: float, decimals: int = 1) -> str:
    return f"{abs(v):.{decimals}f}%"


def _distance(window: int) -> Callable[[pd.DataFrame], pd.Series]:
    def compute(frame: pd.DataFrame) -> pd.Series:
        sma = frame["close"].rolling(window).mean()
        return frame["close"] / sma.replace(0, np.nan) - 1.0
    return compute


def _provider(cls, **params) -> Callable[[pd.DataFrame], pd.Series]:
    return lambda frame: cls(**params)._compute(frame)


def _side(v: float, above: str, below: str) -> str:
    return above if v >= 0 else below


CANDIDATES: List[Candidate] = [
    # Trend and distance: one fact, said several ways.
    Candidate("distance_200", "Distance from the 200-day average", _distance(200), family="trend",
              phrase=lambda v: f" closed {_pct(v * 100)} {_side(v, 'above', 'below')} its 200-day average",
              high_word="far above", low_word="far below"),
    Candidate("distance_50", "Distance from the 50-day average", _distance(50), family="trend",
              phrase=lambda v: f" closed {_pct(v * 100)} {_side(v, 'above', 'below')} its 50-day average",
              high_word="far above", low_word="far below"),
    Candidate("ppo", "12-day against 26-day average", _provider(tsp.PpoSignalProvider), family="trend",
              phrase=lambda v: f"'s 12-day average was {_pct(v)} {_side(v, 'above', 'below')} its 26-day average",
              high_word="far above", low_word="far below"),
    Candidate("roc", "20-day change", _provider(tsp.RocSignalProvider), family="trend",
              phrase=lambda v: f" closed {'up' if v >= 0 else 'down'} {_pct(v)} over 20 sessions",
              high_word="far up", low_word="far down"),
    Candidate("tsmom", "12-month change, last month left out", _provider(tsp.TimeSeriesMomentumSignalProvider),
              family="trend",
              phrase=lambda v: f" was {'up' if v >= 0 else 'down'} {_pct(v * 100)} over the 12 months to a month before",
              high_word="far up", low_word="far down"),
    # RSI is the share of up-moves in its smoothed average moves.
    Candidate("rsi", "Share of up-moves (14-day RSI)", _provider(tsp.RsiSignalProvider), family="trend",
              phrase=lambda v: f"'s gains made up {v:.0f}% of its daily moves, up and down, over about the last 14 sessions (its 14-day RSI)"),
    # Range and volatility.
    Candidate("bb_bandwidth", "Width of its 20-day band", _provider(tsp.BbBandwidthSignalProvider), family="range",
              phrase=lambda v: f"'s band two standard deviations either side of its 20-day average was {_pct(v * 100)} of the price wide",
              high_word="wide", low_word="narrow"),
    Candidate("natr", "Average daily range", _provider(tsp.NatrSignalProvider), family="range",
              phrase=lambda v: f"'s daily range averaged {_pct(v)} of its price over 14 sessions",
              high_word="wide", low_word="narrow"),
    Candidate("realized_vol", "21-day volatility", _provider(tsp.RealizedVolSignalProvider), family="range",
              phrase=lambda v: f"'s 21-day volatility was {_pct(v * 100, 0)} a year"),
    # The 52-week pair.
    Candidate("distance_52w_high", "Distance from the 52-week high", _provider(tsp.DistanceTo52wHighProvider),
              family="year",
              phrase=lambda v: " closed at its 52-week high" if v >= -0.05 else f" closed {_pct(v)} below its 52-week high",
              high_word="close to its high", low_word="far below its high"),
    Candidate("distance_52w_low", "Distance from the 52-week low", _provider(tsp.DistanceTo52wLowProvider),
              family="year",
              phrase=lambda v: " closed at its 52-week low" if v <= 0.05 else f" closed {_pct(v)} above its 52-week low",
              high_word="far above its low", low_word="close to its low"),
    # Volume. The money flow index is the share of price-weighted volume on
    # days the price rose.
    Candidate("rvol", "Volume against its 20-day average", _provider(tsp.RvolSignalProvider), volume_based=True,
              family="volume", phrase=lambda v: f"'s volume was {v:.1f} times its 20-day average"),
    Candidate("mfi", "Volume on rising days (money flow)", _provider(tsp.MfiSignalProvider), volume_based=True,
              family="volume",
              phrase=lambda v: f" traded {v:.0f}% of its dollar volume over 14 sessions on days its price rose"),
    # Trend strength.
    Candidate("adx", "Trend strength (ADX)", _provider(tsp.AdxSignalProvider), family="strength",
              phrase=lambda v: f"'s 14-day ADX, a 0-to-100 gauge of how strongly its price trended either way, was {v:.0f}",
              high_word="strong", low_word="weak"),
]

# Always reported, unusual or not.
ALWAYS = ("distance_200", "distance_50")


# ── Results ──────────────────────────────────────────────────────────────────

@dataclass
class EarlierRun:
    start: date
    close: float
    change: Dict[int, Optional[float]]        # sessions later → change


@dataclass
class Followed:
    days: int                                  # days with the later close known
    median: Dict[int, Optional[float]]
    share_higher: Dict[int, Optional[float]]


@dataclass
class Reading:
    key: str
    label: str
    value: float
    as_of: date
    side: str                                  # "high" | "low"
    share: float                               # of days at least this extreme
    days: int                                  # days in the history
    earlier_runs: int
    recent_runs: List[date]
    record_value: float
    record_date: date
    history_start: date
    unusual: bool
    ignored: Optional[str]                     # why it cannot count, if so
    runs: List[EarlierRun] = field(default_factory=list)
    followed: Optional[Followed] = None
    baseline: Optional[Followed] = None
    too_few: bool = False
    sentence: str = ""
    family: str = ""
    # Other unusual readings in the same family, by label (not shown apart).
    also: List[str] = field(default_factory=list)


@dataclass
class Scan:
    symbol: str
    status: str                                # "ok" | "too_little_history" | "no_data"
    as_of: Optional[date]
    first_bar: Optional[date]
    items: List[Reading]                       # unusual, rarest first (≤ 3)
    always: List[Reading]                      # distance from the 200- and 50-day averages
    nothing_unusual: Optional[str]
    last_unusual: Optional[date]
    message: Optional[str] = None


# ── Reading the bars ─────────────────────────────────────────────────────────

def stored_frame(db: Session, symbol: str) -> pd.DataFrame:
    """Every stored bar, as get_price_frame shapes them, read only: no fetch."""
    rows = db.execute(
        select(PriceBar).where(PriceBar.symbol == symbol).order_by(PriceBar.trading_date.asc())
    ).scalars().all()
    if not rows:
        return pd.DataFrame()
    frame = pd.DataFrame([{
        "date": r.trading_date, "open": r.open, "high": r.high, "low": r.low, "close": r.close,
        "adjusted_close": r.adjusted_close, "volume": r.volume, "split_coefficient": r.split_coefficient,
    } for r in rows])
    frame["date"] = pd.to_datetime(frame["date"])
    return frame.set_index("date").sort_index()


# ── The arithmetic ───────────────────────────────────────────────────────────

def _runs(mask: np.ndarray) -> List[Tuple[int, int]]:
    """(first, last) index of each run of True, runs split when more than
    RUN_GAP sessions pass between two True days."""
    idx = np.flatnonzero(mask)
    if idx.size == 0:
        return []
    runs, start, prev = [], idx[0], idx[0]
    for i in idx[1:]:
        if i - prev > RUN_GAP:
            runs.append((start, prev))
            start = i
        prev = i
    runs.append((start, prev))
    return runs


def _forward(closes: np.ndarray, at: int, n: int) -> Optional[float]:
    j = at + n
    if j >= closes.size or closes[at] <= 0:
        return None
    return float(closes[j] / closes[at] - 1.0)


def _followed(closes: np.ndarray, days: np.ndarray) -> Followed:
    median: Dict[int, Optional[float]] = {}
    higher: Dict[int, Optional[float]] = {}
    counted = 0
    for n in FOLLOW:
        changes = [c for c in (_forward(closes, int(i), n) for i in days) if c is not None]
        median[n] = float(np.median(changes)) if changes else None
        higher[n] = (sum(1 for c in changes if c > 0) / len(changes)) if changes else None
        if n == FOLLOW[0]:
            counted = len(changes)
    return Followed(days=counted, median=median, share_higher=higher)


def _assess(c: Candidate, series: pd.Series, closes: np.ndarray, frame_index: pd.DatetimeIndex,
            at: int, with_followed: bool, early: np.ndarray) -> Optional[Reading]:
    """Rarity of the value at position `at` against all valid history up to it."""
    values = series.to_numpy(dtype=float)
    valid = np.isfinite(values)
    valid[:WARMUP] = False
    valid[at + 1:] = False
    if c.volume_based:
        valid &= ~early
    if not np.isfinite(values[at]) or valid.sum() < 2:
        return None
    v = values[at]
    hist = np.where(valid, values, np.nan)
    med = float(np.nanmedian(hist))
    high = v >= med
    extreme = valid & ((values >= v) if high else (values <= v))
    days = int(valid.sum())
    share = float(extreme.sum()) / days
    runs = _runs(extreme)
    earlier = [r for r in runs if not (r[0] <= at <= r[1])]
    # The record, on this side.
    pos = int(np.nanargmax(hist) if high else np.nanargmin(hist))

    ignored: Optional[str] = None
    as_of = frame_index[at].date()
    if c.volume_based and early[at]:
        ignored = "A half-day session: its volume says nothing about interest in the stock."
    else:
        same = valid & np.isclose(values, v, rtol=0, atol=1e-9)
        if same.sum() / days > AT_LIMIT_SHARE:
            ignored = "This exact value recurs on more than 1% of days: the indicator is at its limit, not rare."
    unusual = ignored is None and share <= UNUSUAL_SHARE and len(earlier) <= UNUSUAL_RUNS

    first_valid = int(np.flatnonzero(valid)[0])
    reading = Reading(
        key=c.key, label=c.label, value=float(v), as_of=as_of, side="high" if high else "low",
        share=share, days=days, earlier_runs=len(earlier),
        recent_runs=[frame_index[s].date() for s, _ in earlier[-RECENT_RUNS_SHOWN:]][::-1],
        record_value=float(values[pos]), record_date=frame_index[pos].date(),
        history_start=frame_index[first_valid].date(), unusual=unusual, ignored=ignored,
    )
    if with_followed:
        reading.runs = [
            EarlierRun(start=frame_index[s].date(), close=float(closes[s]),
                       change={n: _forward(closes, s, n) for n in FOLLOW})
            for s, _ in earlier
        ]
        earlier_days = np.concatenate([np.arange(s, e + 1) for s, e in earlier]) if earlier else np.array([], int)
        earlier_days = earlier_days[extreme[earlier_days]] if earlier_days.size else earlier_days
        reading.followed = _followed(closes, earlier_days)
        reading.baseline = _followed(closes, np.flatnonzero(valid))
        reading.too_few = len(earlier) < TOO_FEW_RUNS
    return reading


# ── Words ────────────────────────────────────────────────────────────────────

def _day(d: date) -> str:
    return f"{d:%b} {d.day}, {d.year}"


def _share(s: float) -> str:
    pct = s * 100
    if pct < 1:
        return f"{pct:.1f}%"
    if pct < 10:
        return f"{pct:.0f}%" if abs(pct - round(pct)) < 0.05 else f"{pct:.1f}%"
    return f"{pct:.0f}%"


def sentence(symbol: str, c: Candidate, r: Reading) -> str:
    """Facts and dates only: what it closed at, how often it has been at
    least this extreme since when, in how many earlier runs."""
    lead = f"{symbol}{c.phrase(r.value)} on {_day(r.as_of)}."
    word = c.high_word if r.side == "high" else c.low_word
    runs = r.earlier_runs
    runs_text = "no earlier run" if runs == 0 else f"{runs} earlier {'run' if runs == 1 else 'runs'}"
    since = f"{r.history_start:%b} {r.history_start.year}"
    rest = f" It has been at least this {word} on {_share(r.share)} of days since {since}, in {runs_text}."
    # One minus sign, the app's, wherever a negative figure is printed.
    return re.sub(r"(?<![\w])-(?=\d)", "\u2212", lead + rest)


# ── The scan ─────────────────────────────────────────────────────────────────

def scan_frame(symbol: str, raw: pd.DataFrame, as_of: Optional[date] = None,
               years: Optional[int] = None) -> Scan:
    symbol = symbol.upper()
    if raw.empty:
        return Scan(symbol, "no_data", None, None, [], [], None, None,
                    message=f"Livermore has no stored prices for {symbol}.")
    # Adjusted on the whole stored history, then cut: today's basis for any as_of.
    frame = tsp.adjusted_ohlcv(raw)
    if as_of is not None:
        frame = frame[frame.index <= pd.Timestamp(as_of)]
    if years is not None and not frame.empty:
        start = frame.index[-1] - pd.DateOffset(years=years)
        frame = frame[frame.index >= start]
    if frame.empty:
        return Scan(symbol, "no_data", None, None, [], [], None, None,
                    message=f"Livermore has no stored prices for {symbol} on or before that date.")
    first, last = frame.index[0].date(), frame.index[-1].date()
    if (frame.index[-1] - frame.index[0]).days < MIN_YEARS * 365 or len(frame) <= WARMUP + 20:
        return Scan(symbol, "too_little_history", last, first, [], [], None, None,
                    message=f"{symbol}'s stored prices begin {_day(first)}: fewer than {MIN_YEARS} years, too little history to say what is unusual.")

    closes = frame["close"].to_numpy(dtype=float)
    at = len(frame) - 1
    series = {c.key: c.compute(frame) for c in CANDIDATES}
    early = np.array([is_early_close(d.date()) for d in frame.index])

    readings: List[Reading] = []
    for c in CANDIDATES:
        r = _assess(c, series[c.key], closes, frame.index, at, with_followed=True, early=early)
        if r is None:
            continue
        r.sentence = sentence(symbol, c, r)
        r.family = c.family
        readings.append(r)

    # The rarest of each family, its other unusual members listed under it.
    rarest = sorted((r for r in readings if r.unusual), key=lambda r: (r.earlier_runs, r.share))
    shown: Dict[str, Reading] = {}
    for r in rarest:
        if r.family in shown:
            shown[r.family].also.append(r.label)
        else:
            shown[r.family] = r
    unusual = list(shown.values())[:MAX_ITEMS]
    always = [r for r in readings if r.key in ALWAYS]

    nothing: Optional[str] = None
    last_unusual: Optional[date] = None
    if not unusual:
        nothing = f"Nothing in its trend or indicators was unusual at the close on {_day(last)}."
        for back in range(1, LAST_UNUSUAL_LOOKBACK + 1):
            pos = at - back
            if pos <= WARMUP:
                break
            found = False
            for c in CANDIDATES:
                r = _assess(c, series[c.key], closes, frame.index, pos, with_followed=False, early=early)
                if r is not None and r.unusual:
                    found = True
                    break
            if found:
                last_unusual = frame.index[pos].date()
                break
    return Scan(symbol, "ok", last, first, unusual, always, nothing, last_unusual)


def scan(db: Session, symbol: str, as_of: Optional[date] = None, years: Optional[int] = None) -> Scan:
    return scan_frame(symbol, stored_frame(db, symbol.upper()), as_of=as_of, years=years)
