"""When the US stock market is open: weekdays less NYSE full-day holidays.

Computed from the exchange's published rules rather than a list that has to
be kept up to date, plus the days it closed by special decision. Early-close
days (the day after Thanksgiving, Christmas Eve, the day before Independence
Day) are trading days: they have a real, if short, session and a real bar.

Used to keep a price bar dated on a day the exchange was closed out of the
store (2026-12-25: AAPL and MSFT gained a Christmas Day bar repeating the
24th's close, a session that never happened, which fed every average and
range built on stored bars).
"""
from __future__ import annotations

from datetime import date, timedelta
from functools import lru_cache

# Closures the rules do not produce: national days of mourning and the like.
SPECIAL_CLOSURES = frozenset({
    date(2001, 9, 11), date(2001, 9, 12), date(2001, 9, 13), date(2001, 9, 14),  # September 11
    date(2004, 6, 11),   # President Reagan
    date(2007, 1, 2),    # President Ford
    date(2012, 10, 29), date(2012, 10, 30),  # Hurricane Sandy
    date(2018, 12, 5),   # President G. H. W. Bush
    date(2025, 1, 9),    # President Carter
})


def _nth_weekday(year: int, month: int, weekday: int, n: int) -> date:
    """The n-th `weekday` (Monday 0) of the month; n = -1 is the last."""
    if n > 0:
        first = date(year, month, 1)
        return first + timedelta(days=(weekday - first.weekday()) % 7 + 7 * (n - 1))
    last = date(year + (month == 12), month % 12 + 1, 1) - timedelta(days=1)
    return last - timedelta(days=(last.weekday() - weekday) % 7)


def _easter(year: int) -> date:
    """Western Easter Sunday (Anonymous Gregorian algorithm)."""
    a, b, c = year % 19, year // 100, year % 100
    d, e = b // 4, b % 4
    f = (b + 8) // 25
    g = (b - f + 1) // 3
    h = (19 * a + b - d - g + 15) % 30
    i, k = c // 4, c % 4
    l = (32 + 2 * e + 2 * i - h - k) % 7
    m = (a + 11 * h + 22 * l) // 451
    month = (h + l - 7 * m + 114) // 31
    day = (h + l - 7 * m + 114) % 31 + 1
    return date(year, month, day)


def _observed(day: date) -> date:
    """A Saturday holiday is kept the Friday before, a Sunday one the Monday after."""
    if day.weekday() == 5:
        return day - timedelta(days=1)
    if day.weekday() == 6:
        return day + timedelta(days=1)
    return day


@lru_cache(maxsize=None)
def holidays(year: int) -> frozenset:
    days = {
        _nth_weekday(year, 1, 0, 3),     # Martin Luther King Jr. Day
        _nth_weekday(year, 2, 0, 3),     # Washington's Birthday
        _easter(year) - timedelta(days=2),  # Good Friday
        _nth_weekday(year, 5, 0, -1),    # Memorial Day
        _observed(date(year, 7, 4)),     # Independence Day
        _nth_weekday(year, 9, 0, 1),     # Labor Day
        _nth_weekday(year, 11, 3, 4),    # Thanksgiving
        _observed(date(year, 12, 25)),   # Christmas
    }
    # New Year's Day on a Saturday is not moved back into the old year.
    new_year = date(year, 1, 1)
    if new_year.weekday() == 6:
        days.add(new_year + timedelta(days=1))
    elif new_year.weekday() < 5:
        days.add(new_year)
    if year >= 2022:
        days.add(_observed(date(year, 6, 19)))   # Juneteenth, a market holiday from 2022
    return frozenset(days)


def is_trading_day(day: date) -> bool:
    return day.weekday() < 5 and day not in holidays(day.year) and day not in SPECIAL_CLOSURES


def is_us_listed(symbol: str) -> bool:
    """Whether a stored symbol follows the US exchange calendar.

    Other markets carry an exchange suffix in the provider's convention
    (600519.SS, 0700.HK, SHOP.TO); a US class share has a one-letter one
    (BRK.B). Index and spot series (^GSPC, WTI_SPOT) are written elsewhere.

    A one-letter suffix is read as a US class share. Yahoo-style London or
    Tokyo symbols (VOD.L, 7203.T) would be read as US too and lose their bars
    on US holidays; none is stored today (the provider's convention is
    .LON / .TRT style), so check here before adding any.
    """
    head, dot, suffix = symbol.partition(".")
    return not dot or len(suffix) == 1


def is_early_close(day: date) -> bool:
    """A trading day the exchange closes at 1 pm: the day after Thanksgiving,
    Christmas Eve, and the day before Independence Day, when each is a
    trading day. Volume on these days is about half a normal session's, so a
    volume reading on one says nothing about interest in the stock.

    The rule is applied to every year. The exchange has varied it in the
    past (some years had no 3 July early close); treating such a day as a
    half-day only drops that day's volume readings, which is the cautious
    side.
    """
    if not is_trading_day(day):
        return False
    thanksgiving = _nth_weekday(day.year, 11, 3, 4)
    if day == thanksgiving + timedelta(days=1):
        return True
    if day.month == 12 and day.day == 24:
        return True
    if day.month == 7 and day.day == 3:
        return True
    return False
