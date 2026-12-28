from __future__ import annotations

import logging
import time
from datetime import date, datetime, timedelta
from typing import Optional

from sqlalchemy import desc, select
from sqlalchemy.orm import Session

from app.core.config import get_settings
from app.models.data_fetch_log import DataFetchLog
from app.models.price_bar import PriceBar
from app.services.market_calendar import follows_us_calendar, is_trading_day
from app.services.alpha_vantage import AlphaVantageClient, AlphaVantageError, AlphaVantageRateLimitError

logger = logging.getLogger(__name__)

# (symbol, day) pairs already warned about in this process: the provider's
# series can repeat a closed-day row on every fetch, and sweeps fetch
# thousands of symbols, so each pair is said once per process.
_warned_closed_days: set = set()


class PriceCacheService:
    def __init__(self, client: AlphaVantageClient) -> None:
        self.client = client
        self.settings = get_settings()

    def is_stale(self, latest_date: Optional[date], reference_date: date) -> bool:
        if latest_date is None:
            return True
        cutoff = date.today() - timedelta(days=self.settings.price_cache_stale_hours // 24 + 3)
        return latest_date < min(reference_date, cutoff)

    def get_latest_date(self, db: Session, symbol: str) -> Optional[date]:
        return db.scalar(
            select(PriceBar.trading_date)
            .where(PriceBar.symbol == symbol)
            .order_by(desc(PriceBar.trading_date))
            .limit(1)
        )

    def get_earliest_date(self, db: Session, symbol: str) -> Optional[date]:
        return db.scalar(
            select(PriceBar.trading_date)
            .where(PriceBar.symbol == symbol)
            .order_by(PriceBar.trading_date.asc())
            .limit(1)
        )

    def get_bar_count(self, db: Session, symbol: str) -> int:
        from sqlalchemy import func
        return db.scalar(
            select(func.count()).select_from(PriceBar).where(PriceBar.symbol == symbol)
        ) or 0

    async def ensure_history(
        self,
        db: Session,
        symbol: str,
        required_from: date,
        required_through: Optional[date] = None,
        force: bool = False,
    ) -> None:
        """
        Fetches TIME_SERIES_DAILY_ADJUSTED (full) if cache is stale relative to required_from.
        Pass force=True to bypass the stale check (e.g. for display-critical data like
        the market overview homepage, where we always want the freshest available bar).
        Uses INSERT OR IGNORE / ON CONFLICT DO NOTHING — never deletes existing rows.
        If the fetch fails but cached data covers the required date range, the error is
        logged but not re-raised so the backtest can proceed with cached data.
        """
        latest = self.get_latest_date(db, symbol)
        earliest = self.get_earliest_date(db, symbol)

        # Fresh if: latest is recent AND earliest covers the required lookback
        not_stale = not self.is_stale(latest, date.today())
        has_lookback = earliest is not None and earliest <= required_from
        if not force and not_stale and has_lookback:
            return

        start_ms = time.monotonic()
        fetch_status = "success"
        error_msg: Optional[str] = None
        bars_upserted = 0

        try:
            bars = await self.client.fetch_daily_adjusted(symbol, outputsize="full")
            bars_upserted = self._upsert_bars(db, symbol, bars)
            db.commit()
        except (AlphaVantageRateLimitError, AlphaVantageError) as exc:
            fetch_status = "rate_limited" if isinstance(exc, AlphaVantageRateLimitError) else "error"
            error_msg = str(exc)
            db.rollback()
            end_date = required_through or date.today()
            cache_covers_range = (
                earliest is not None
                and earliest <= required_from
                and latest is not None
                and latest >= end_date
            )
            if not cache_covers_range:
                raise
        finally:
            duration_ms = int((time.monotonic() - start_ms) * 1000)
            self._log(db, symbol, fetch_status, bars_upserted, error_msg, duration_ms)

    async def top_up(self, db: Session, symbol: str, through: date, outputsize: str = "compact") -> int:
        """Add the provider's newest bars, up to and including `through`.

        A bar dated after `through` is a session that has not closed. Rows are
        never updated once written, so a half-finished day stored now would
        stay half-finished; it is left out.
        """
        start_ms = time.monotonic()
        status = "success"
        error_msg: Optional[str] = None
        upserted = 0
        try:
            bars = await self.client.fetch_daily_adjusted(symbol, outputsize=outputsize)
            upserted = self._upsert_bars(db, symbol, [b for b in bars if b["trading_date"] <= through])
            db.commit()
            return upserted
        except Exception as exc:
            status = "rate_limited" if isinstance(exc, AlphaVantageRateLimitError) else "error"
            # Only a provider message is safe to keep: an httpx error's text
            # holds the request URL, and with it the API key.
            error_msg = str(exc) if isinstance(exc, AlphaVantageError) else type(exc).__name__
            db.rollback()
            raise
        finally:
            duration_ms = int((time.monotonic() - start_ms) * 1000)
            self._log(db, symbol, status, upserted, error_msg, duration_ms, fetch_type=f"daily_{outputsize}")

    # PostgreSQL caps query parameters at 65535; 12 columns per row → 5461 rows max per batch.
    _UPSERT_CHUNK_SIZE = 1000

    def _upsert_bars(self, db: Session, symbol: str, bars: list[dict]) -> int:
        # No bar for a day the exchange was closed. The provider's daily series
        # held a 2026-12-25 row for AAPL and MSFT repeating the 24th's close;
        # stored, it was a session that never happened inside every average
        # and range. Rows are never updated once written, so it has to be kept
        # out here, on the one path every provider bar takes.
        #
        # Only for a symbol on the US exchange calendar: BTCUSD trades every
        # day, and its weekend and holiday bars are real (refused from #455
        # until 2026-12-28). Decided from the name and the provider's own
        # dates; the stored dates are read only when a bar would be refused.
        days = [bar["trading_date"] for bar in bars]
        guarded = follows_us_calendar(symbol, days)
        if guarded and not all(is_trading_day(d) for d in days):
            guarded = follows_us_calendar(symbol, days + self._stored_weekend_days(db, symbol))
        kept = [bar for bar in bars if not guarded or is_trading_day(bar["trading_date"])]
        if len(kept) < len(bars):
            # Said, not silent: rows are never updated once written, so if the
            # calendar were ever wrong about a real session its bar would be
            # gone for good. This line is how that would show. WARNING, not
            # INFO: production prints INFO only for the loggers in
            # core/app_logging.INFO_LOGGERS, and a provider bar on a closed
            # day is an anomaly. Once per symbol and day per process.
            dropped = sorted({bar["trading_date"] for bar in bars} - {bar["trading_date"] for bar in kept})
            new = [d for d in dropped if (symbol, d) not in _warned_closed_days]
            if new:
                _warned_closed_days.update((symbol, d) for d in new)
                logger.warning("%s: %d bar(s) on days the exchange was closed not stored: %s",
                               symbol, len(new), ", ".join(d.isoformat() for d in new[-5:]))
        bars = kept
        if not bars:
            return 0

        from app.core.config import get_settings
        is_sqlite = "sqlite" in get_settings().database_url
        fetched_at = datetime.utcnow()
        rows = [
            {
                "symbol": bar["symbol"],
                "trading_date": bar["trading_date"],
                "open": bar["open"],
                "high": bar["high"],
                "low": bar["low"],
                "close": bar["close"],
                "adjusted_close": bar["adjusted_close"],
                "volume": bar["volume"],
                "dividend_amount": bar.get("dividend_amount", 0.0),
                "split_coefficient": bar.get("split_coefficient", 1.0),
                "source": "alpha_vantage",
                "fetched_at": fetched_at,
            }
            for bar in bars
        ]

        total = 0
        for i in range(0, len(rows), self._UPSERT_CHUNK_SIZE):
            chunk = rows[i : i + self._UPSERT_CHUNK_SIZE]
            if is_sqlite:
                from sqlalchemy.dialects.sqlite import insert as sqlite_insert
                stmt = sqlite_insert(PriceBar).prefix_with("OR IGNORE").values(chunk)
            else:
                from sqlalchemy.dialects.postgresql import insert as pg_insert
                stmt = (
                    pg_insert(PriceBar)
                    .values(chunk)
                    .on_conflict_do_nothing(index_elements=["symbol", "trading_date"])
                )
            result = db.execute(stmt)
            total += result.rowcount if result.rowcount >= 0 else len(chunk)

        return total

    @staticmethod
    def _stored_weekend_days(db: Session, symbol: str) -> list[date]:
        """The symbol's stored Saturday and Sunday dates (the guard's evidence)."""
        rows = db.execute(select(PriceBar.trading_date).where(PriceBar.symbol == symbol)).scalars()
        return [d for d in rows if d.weekday() >= 5]

    def _log(
        self,
        db: Session,
        symbol: str,
        status: str,
        bars_upserted: int,
        error_message: Optional[str],
        duration_ms: int,
        fetch_type: str = "daily_full",
    ) -> None:
        try:
            db.add(
                DataFetchLog(
                    symbol=symbol,
                    fetch_type=fetch_type,
                    status=status,
                    bars_upserted=bars_upserted,
                    error_message=error_message,
                    duration_ms=duration_ms,
                )
            )
            db.commit()
        except Exception:
            db.rollback()
