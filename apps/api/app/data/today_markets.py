"""Market today (revamp E1): the catalogue of cards Today can show.

Every entry was checked against production on 2026-12-06, through routes that
write nothing: `/api/live/quotes` (a live number), `/api/data/status/{symbol}`
(stored daily history) and `/api/data/intraday/{symbol}` (1D and 1W).

R27: a card never names a number it is not. An index entry's number is the
index level; a fund entry's number is the fund's price and the entry is named
as the fund, with what it tracks. Where production serves no index level
(Nasdaq-100, PHLX Semiconductor), the card is a fund that tracks it, never the
index's name on a fund's price.

The card and its chart are always the same instrument: `symbol` backs both.

Search runs on the device over this list; the app keeps which entries are
shown. A fund's card name is short, "<what> · <ticker>" ("Semis · SOXQ"):
with the price in dollars, the ticker says it is a fund (R27), and the full
name and what it tracks are in the search and the panel. `default_on` is the
set a new user starts with (the four in the prototype Jimmy approved).
"""
from __future__ import annotations

from dataclasses import dataclass
from typing import Dict, List, Optional, Tuple

CHECKED_ON = "2026-12-06"

INDEX, FUND = "index", "fund"
POINTS, USD = "points", "usd"

LARGE_COMPANY_LIST = "large_company_list"
LARGE_COMPANY_NOTE = (
    "Livermore's large-company list: close to the S&P 500 but not the same "
    "list (it holds some companies that are not members, such as TSM and ASML)."
)


@dataclass(frozen=True)
class Entry:
    id: str
    symbol: str
    name: str           # in full, for search and the panel
    short_name: str     # on the card: a fund's is "<what> · <ticker>", at most 16 characters
    kind: str           # index | fund
    group: str          # broad | international | industry | sector | commodity | rates | volatility
    number_is: str      # what the number on the card is (R27)
    unit: str           # points | usd
    tracks: Optional[str] = None
    members: Optional[str] = None
    members_note: Optional[str] = None
    default_on: bool = False


def _index(id: str, symbol: str, name: str, short: str, group: str = "broad", *,
           members: Optional[str] = None, members_note: Optional[str] = None,
           default_on: bool = False) -> Entry:
    return Entry(id=id, symbol=symbol, name=name, short_name=short, kind=INDEX, group=group,
                 number_is=f"{name} index level", unit=POINTS, members=members,
                 members_note=members_note, default_on=default_on)


def _fund(symbol: str, name: str, short: str, group: str, tracks: str) -> Entry:
    return Entry(id=symbol.lower(), symbol=symbol, name=name, short_name=short, kind=FUND,
                 group=group, number_is=f"{symbol} fund price, in dollars", unit=USD,
                 tracks=tracks, members=None,
                 members_note="Livermore has no list of this fund's holdings.")


NO_MEMBERS = "Livermore has no member list for this index."
RANKING_OFF_NOTE = "Livermore isn't ranking this index's stocks yet."

# Member lists the movers route can still rank on request (`preview=true`),
# while the catalogue offers none to the app.
RANKED = {"sp500": LARGE_COMPANY_LIST}

CATALOGUE: List[Entry] = [
    # Broad indexes, as index levels.
    # The stocks section is switched off until Jimmy decides how the ranking
    # gets its prices (2026-12-06): no member list in the catalogue, so the app
    # shows the note and never asks. The list and the ranking stay (RANKED).
    _index("sp500", "^GSPC", "S&P 500", "S&P 500", members_note=RANKING_OFF_NOTE, default_on=True),
    _index("nasdaq", "^IXIC", "Nasdaq Composite", "Nasdaq", members_note=NO_MEMBERS, default_on=True),
    _index("dow", "^DJI", "Dow Jones Industrial Average", "Dow", members_note=NO_MEMBERS, default_on=True),
    _index("russell2000", "^RUT", "Russell 2000", "Russell 2000", members_note=NO_MEMBERS, default_on=True),
    _index("vix", "^VIX", "Cboe Volatility Index", "VIX", "volatility", members_note=NO_MEMBERS),
    # Broad, as funds (no index level is served for these).
    _fund("QQQ", "Invesco QQQ Trust", "Nasdaq-100 · QQQ", "broad", "Nasdaq-100 Index"),
    _fund("MDY", "SPDR S&P MidCap 400 ETF", "Midcap · MDY", "broad", "S&P MidCap 400 Index"),
    # International.
    _fund("EFA", "iShares MSCI EAFE ETF", "EAFE · EFA", "international", "MSCI EAFE Index"),
    _fund("EEM", "iShares MSCI Emerging Markets ETF", "Emerging · EEM", "international",
          "MSCI Emerging Markets Index"),
    _fund("FXI", "iShares China Large-Cap ETF", "China · FXI", "international",
          "FTSE China 50 Index"),
    # Industries.
    _fund("SOXQ", "Invesco PHLX Semiconductor ETF", "Semis · SOXQ", "industry",
          "PHLX Semiconductor Sector Index"),
    _fund("SOXX", "iShares Semiconductor ETF", "Semis · SOXX", "industry",
          "NYSE Semiconductor Index (not the PHLX Semiconductor Index)"),
    _fund("KBE", "SPDR S&P Bank ETF", "Banks · KBE", "industry", "S&P Banks Select Industry Index"),
    _fund("KRE", "SPDR S&P Regional Banking ETF", "Reg banks · KRE", "industry",
          "S&P Regional Banks Select Industry Index"),
    _fund("XBI", "SPDR S&P Biotech ETF", "Biotech · XBI", "industry",
          "S&P Biotechnology Select Industry Index"),
    _fund("XOP", "SPDR S&P Oil & Gas Exploration & Production ETF", "Oil E&P · XOP",
          "industry", "S&P Oil & Gas Exploration & Production Select Industry Index"),
    _fund("IGV", "iShares Expanded Tech-Software Sector ETF", "Software · IGV", "industry",
          "S&P North American Expanded Technology Software Index"),
    # The 11 sector funds Today's "Where money moved" uses.
    _fund("XLK", "Technology Select Sector SPDR Fund", "Tech · XLK", "sector",
          "Technology Select Sector Index"),
    _fund("XLC", "Communication Services Select Sector SPDR Fund", "Comms · XLC", "sector",
          "Communication Services Select Sector Index"),
    _fund("XLY", "Consumer Discretionary Select Sector SPDR Fund", "Discret · XLY",
          "sector", "Consumer Discretionary Select Sector Index"),
    _fund("XLP", "Consumer Staples Select Sector SPDR Fund", "Staples · XLP", "sector",
          "Consumer Staples Select Sector Index"),
    _fund("XLV", "Health Care Select Sector SPDR Fund", "Health · XLV", "sector",
          "Health Care Select Sector Index"),
    _fund("XLF", "Financial Select Sector SPDR Fund", "Finance · XLF", "sector",
          "Financial Select Sector Index"),
    _fund("XLI", "Industrial Select Sector SPDR Fund", "Indust. · XLI", "sector",
          "Industrial Select Sector Index"),
    _fund("XLE", "Energy Select Sector SPDR Fund", "Energy · XLE", "sector",
          "Energy Select Sector Index"),
    _fund("XLB", "Materials Select Sector SPDR Fund", "Materials · XLB", "sector",
          "Materials Select Sector Index"),
    _fund("XLRE", "Real Estate Select Sector SPDR Fund", "Realty · XLRE", "sector",
          "Real Estate Select Sector Index"),
    _fund("XLU", "Utilities Select Sector SPDR Fund", "Utility · XLU", "sector",
          "Utilities Select Sector Index"),
    # Commodities, as funds: not spot prices, not futures.
    _fund("GLD", "SPDR Gold Shares", "Gold · GLD", "commodity", "the price of gold bullion"),
    _fund("SLV", "iShares Silver Trust", "Silver · SLV", "commodity", "the price of silver"),
    _fund("USO", "United States Oil Fund", "Oil · USO", "commodity",
          "WTI crude oil, through futures contracts (not the spot price)"),
    # Rates and the dollar.
    _fund("TLT", "iShares 20+ Year Treasury Bond ETF", "Bonds · TLT", "rates",
          "ICE U.S. Treasury 20+ Year Index"),
    _fund("UUP", "Invesco DB US Dollar Index Bullish Fund", "Dollar · UUP", "rates",
          "the US dollar against six major currencies, through futures"),
]

BY_ID: Dict[str, Entry] = {e.id: e for e in CATALOGUE}

# Tried on 2026-12-06 and left out, with the reason. Recorded so nobody adds
# them back without checking what changed.
LEFT_OUT: List[Tuple[str, str]] = [
    ("^NDX", "Nasdaq-100 index level: /api/live/quotes returns nothing. QQQ stands in, named as the fund."),
    ("^SOX", "PHLX Semiconductor index level: no quote. SOXQ stands in, named as the fund."),
    ("^BKX, ^NBI, ^DJT", "Bank, biotech and transport index levels: no quote."),
    ("CLUSD, WTIUSD, USOIL, CL=F, BRENTUSD, UKOIL, BZ=F, CLF26",
     "Crude oil price symbols tried for 'oil price': none returns a quote."),
    ("BZUSD", "Brent crude futures: quotes live, but nothing is stored daily, and futures trade nearly "
              "around the clock while the intraday chart covers 9:30-16:00 New York only, so its 1D "
              "would misstate the day. USO stands in as an oil fund."),
    ("GCUSD", "Gold futures: quotes live, but nothing is stored daily, and the same trading-hours "
              "problem as BZUSD. GLD stands in as a gold fund."),
    ("BTCUSD", "Bitcoin trades every day around the clock; the intraday chart cuts to stock hours."),
    ("SPY, DIA, IWM", "Funds for indexes that already have a card at their index level; two cards "
                      "for one index invite reading a fund's price as the index."),
    ("IAU", "Stored daily prices stop at 2026-09-09; GLD covers gold."),
]

# Entries with no stored daily history on 2026-12-06: scripts/backfill_today_markets.py
# loads them. Until it has run they offer intraday ranges only (R30).
NEEDS_BACKFILL_INDEXES = ["^GSPC", "^DJI", "^IXIC", "^RUT", "^VIX"]
NEEDS_BACKFILL_FUNDS = ["SOXQ", "KBE", "KRE", "XBI", "XOP", "IGV", "EFA", "MDY", "EEM"]
