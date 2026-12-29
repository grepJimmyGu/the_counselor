"""What is unusual today about a stock's trend and indicators (Slice K4).

GET /api/company/{symbol}/signal-scan[?as_of=YYYY-MM-DD&years=N]

Read-only: stored bars only, no provider call, no model call, no write and
no `ensure_history`. When the stored history is behind, the scan is of what
is stored and `as_of` says which day. See app/services/signal_scan.py.
"""
from __future__ import annotations

from datetime import date
from typing import Dict, Optional, Tuple

from fastapi import APIRouter, Depends, Query
from sqlalchemy import func, select
from sqlalchemy.orm import Session

from app.db.session import get_db
from app.models.price_bar import PriceBar
from app.schemas.signal_scan import (
    SignalScanFollowed,
    SignalScanReading,
    SignalScanResponse,
    SignalScanRun,
    SignalScanValue,
)
from app.services import signal_scan as svc

router = APIRouter(prefix="/api/company", tags=["company-signal-scan"])

TOO_FEW_NOTE = "Too few earlier cases to say anything about what followed."
_cache: Dict[Tuple[str, Optional[date], Optional[date], Optional[int]], SignalScanResponse] = {}
_MAX_CACHED = 512


def _followed(f: Optional[svc.Followed]) -> Optional[SignalScanFollowed]:
    if f is None:
        return None
    return SignalScanFollowed(days=f.days, median_20=f.median.get(20), median_60=f.median.get(60),
                              share_higher_20=f.share_higher.get(20), share_higher_60=f.share_higher.get(60))


def _reading(r: svc.Reading) -> SignalScanReading:
    return SignalScanReading(
        key=r.key, label=r.label, value=r.value, as_of=r.as_of, side=r.side, share_of_days=r.share,
        days=r.days, earlier_runs=r.earlier_runs, recent_runs=r.recent_runs, record_value=r.record_value,
        record_date=r.record_date, history_start=r.history_start, unusual=r.unusual, ignored=r.ignored,
        runs=[SignalScanRun(start=x.start, close=x.close, change_20=x.change.get(20), change_60=x.change.get(60))
              for x in r.runs],
        followed=_followed(r.followed), baseline=_followed(r.baseline),
        too_few_cases=r.too_few, too_few_note=TOO_FEW_NOTE if r.too_few else None, sentence=r.sentence,
        family=r.family, also=r.also,
    )


def to_response(s: svc.Scan) -> SignalScanResponse:
    return SignalScanResponse(
        symbol=s.symbol, status=s.status, as_of=s.as_of, first_bar=s.first_bar,
        items=[_reading(r) for r in s.items], always=[_reading(r) for r in s.always],
        nothing_unusual=s.nothing_unusual, last_unusual=s.last_unusual, message=s.message,
        thresholds={"unusual_share": svc.UNUSUAL_SHARE, "unusual_runs": svc.UNUSUAL_RUNS,
                    "run_gap_sessions": svc.RUN_GAP, "at_limit_share": svc.AT_LIMIT_SHARE,
                    "too_few_runs": svc.TOO_FEW_RUNS, "min_years": svc.MIN_YEARS},
        every=[SignalScanValue(key=r.key, label=r.label, value=r.value, side=r.side, share_of_days=r.share,
                               days=r.days, ignored=r.ignored, sentence=r.sentence)
               for r in getattr(s, "readings", [])],
    )


@router.get("/{symbol}/signal-scan", response_model=SignalScanResponse)
def get_signal_scan(
    symbol: str,
    as_of: Optional[date] = Query(None, description="Scan as of this day (on or before it)."),
    years: Optional[int] = Query(None, ge=svc.MIN_YEARS, le=40,
                                 description="Use only the last N years of stored history."),
    db: Session = Depends(get_db),
) -> SignalScanResponse:
    return cached_scan(db, symbol, as_of=as_of, years=years)


def cached_scan(db: Session, symbol: str, as_of: Optional[date] = None,
                years: Optional[int] = None) -> SignalScanResponse:
    """The route's answer, from its cache when the last stored bar is the
    same. Ask (Slice L1) reads the scan through here, so its figures are the
    route's."""
    sym = symbol.upper()
    # Cached per symbol and its last stored bar: a new bar is a new answer.
    last = db.execute(select(func.max(PriceBar.trading_date)).where(PriceBar.symbol == sym)).scalar()
    key = (sym, last, as_of, years)
    hit = _cache.get(key)
    if hit is not None:
        return hit
    result = to_response(svc.scan(db, sym, as_of=as_of, years=years))
    if len(_cache) >= _MAX_CACHED:
        _cache.pop(next(iter(_cache)))
    _cache[key] = result
    return result
