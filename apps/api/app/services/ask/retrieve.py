"""What a question is about, and the items gathered for it.

Every item has an id the model must cite (n1… news, m1 the move, c1 the
closes, s1… sector funds), a date, and the exact fields the model is shown.
Nothing here calls the model, and the model chooses nothing to fetch.

Database reads happen first; the session is closed before any network wait
(trap 13). The symbol's news goes through the existing news cache in its own
short session, because a cache miss writes `news_articles`.
"""
from __future__ import annotations

import re
from dataclasses import dataclass, field
from datetime import date, datetime, timedelta, timezone
from typing import Any, Dict, List, Optional, Sequence, Tuple

from sqlalchemy import select
from sqlalchemy.orm import Session

from app.data.russell3000_sectors import RUSSELL3000_SECTORS
from app.data.sp500_tickers import SP500_TICKERS, is_sp500
from app.models.symbol import SymbolCache
from app.services import today_service as today

NEWS_LIMIT = 8
CLOSES = 30
TITLE_CHARS = 200
SUMMARY_CHARS = 400

# All-caps words that are also tickers but are ordinary words in a question.
STOP_WORDS = {
    "A", "I", "AM", "AN", "AND", "ARE", "AS", "AT", "BE", "BY", "CEO", "DO", "ETF", "EPS", "FOR",
    "GO", "HAS", "IF", "IN", "IPO", "IS", "IT", "ITS", "ME", "MY", "NEW", "NOW", "OF", "ON", "OR",
    "OUT", "SO", "THE", "TO", "UP", "US", "USA", "WAS", "WE", "WHAT", "WHO", "WHY", "YOU", "ALL",
    "ANY", "CAN", "GDP", "CPI", "FED", "SEC", "AI", "EV", "OK", "HOW", "BUY", "SELL", "HOLD",
}

# Words that name a sector fund.
SECTOR_WORDS: List[Tuple[str, str]] = [
    ("consumer discretionary", "XLY"), ("consumer staples", "XLP"), ("real estate", "XLRE"),
    ("health care", "XLV"), ("healthcare", "XLV"), ("communication services", "XLC"),
    ("communications", "XLC"), ("technology", "XLK"), ("tech", "XLK"), ("semiconductors", "XLK"),
    ("financials", "XLF"), ("banks", "XLF"), ("energy", "XLE"), ("oil", "XLE"),
    ("industrials", "XLI"), ("materials", "XLB"), ("utilities", "XLU"),
]

# First words of company names too common to stand for one company.
_COMMON_FIRST = {
    "american", "general", "united", "first", "international", "global", "national", "the",
    "energy", "health", "digital", "royal", "southern", "eastern", "western", "northern",
    "public", "realty", "texas", "capital", "union", "service", "applied", "advanced",
}
_NAME_SUFFIX = re.compile(
    r"\b(inc|incorporated|corp|corporation|co|company|ltd|limited|plc|holdings?|group|"
    r"class [a-c]|common stock|n\.?v|s\.?a|ag|se|lp|llc|the)\b\.?",
    re.IGNORECASE,
)
_DOLLAR = re.compile(r"\$([A-Za-z]{1,5}(?:\.[A-Za-z])?)\b")
_CAPS = re.compile(r"(?<![A-Za-z$])([A-Z]{1,5}(?:\.[A-Z])?)(?![A-Za-z])")
_SYMBOL = re.compile(r"^[A-Z0-9][A-Z0-9.\-]{0,11}$")


def _known() -> set:
    return set(SP500_TICKERS) | set(RUSSELL3000_SECTORS)


@dataclass
class Subject:
    symbol: Optional[str] = None
    other_symbols: List[str] = field(default_factory=list)
    sector_etf: Optional[str] = None


def _normal_name(name: str) -> str:
    cleaned = _NAME_SUFFIX.sub(" ", name.replace(",", " ").replace("&", " and "))
    return re.sub(r"\s+", " ", cleaned).strip().lower()


def company_names(db: Session) -> Dict[str, str]:
    """{normalised name or unique first word: symbol} for the large-company list."""
    members = today.list_members()
    rows = db.execute(select(SymbolCache.symbol, SymbolCache.name).where(SymbolCache.symbol.in_(members))).all()
    names: Dict[str, str] = {}
    firsts: Dict[str, List[str]] = {}
    for sym, name in rows:
        if not name:
            continue
        norm = _normal_name(name)
        if len(norm) >= 3:
            names[norm] = sym
        first = norm.split(" ")[0] if norm else ""
        if len(first) >= 4 and first not in _COMMON_FIRST:
            firsts.setdefault(first, []).append(sym)
    for first, syms in firsts.items():
        if len(syms) == 1 and first not in names:
            names[first] = syms[0]
    return names


def find_subject(question: str, hint: Optional[str], names: Dict[str, str]) -> Subject:
    """The one stock a question is about (plus any others it names), or a
    sector, or neither. A `hint` (the company page the app asked from) wins."""
    known = _known()
    found: List[Tuple[int, str]] = []
    if hint:
        h = hint.strip().upper()
        if _SYMBOL.match(h):
            found.append((-1, h))
    for m in _DOLLAR.finditer(question):
        found.append((m.start(), m.group(1).upper()))
    for m in _CAPS.finditer(question):
        word = m.group(1)
        if word in known and word not in STOP_WORDS:
            found.append((m.start(), word))
    lowered = " " + re.sub(r"[^a-z0-9 ]", " ", question.lower()) + " "
    for name, sym in names.items():
        i = lowered.find(" " + name + " ")
        if i >= 0:
            found.append((i, sym))
    ordered: List[str] = []
    for _, sym in sorted(found, key=lambda p: p[0]):
        if sym not in ordered:
            ordered.append(sym)
    subject = Subject()
    if ordered:
        subject.symbol, subject.other_symbols = ordered[0], ordered[1:]
        return subject
    for word, etf in SECTOR_WORDS:
        if re.search(r"\b" + re.escape(word) + r"\b", question.lower()):
            subject.sector_etf = etf
            break
    return subject


# ── items ────────────────────────────────────────────────────────────────────


@dataclass
class Item:
    id: str
    kind: str                     # news | move | closes | sector
    label: str
    date: Optional[str]           # ISO date or time
    shown: Dict[str, Any]         # exactly what the model is given
    source: Optional[str] = None
    url: Optional[str] = None


@dataclass
class Gathered:
    items: List[Item] = field(default_factory=list)
    picture: Optional[Dict[str, Any]] = None
    picture_item: Optional[str] = None
    note: Optional[str] = None    # e.g. news not looked up on this plan


def _clean(text: Optional[str], limit: int) -> str:
    if not text:
        return ""
    text = re.sub(r"[\x00-\x08\x0b-\x1f\x7f]", " ", text)
    text = re.sub(r"\s+", " ", text).strip()
    return text if len(text) <= limit else text[: limit - 1].rstrip() + "…"


def _pct(value: Optional[float]) -> Optional[float]:
    return None if value is None else round(value * 100, 2)


def news_items(articles: Sequence[Any], start: int = 1) -> List[Item]:
    out: List[Item] = []
    for article in articles[:NEWS_LIMIT]:
        title = _clean(getattr(article, "title", None), TITLE_CHARS)
        if not title:
            continue
        published = getattr(article, "published_at", None)
        when = published.isoformat() if isinstance(published, datetime) else None
        source = getattr(article, "source_name", None)
        url = getattr(article, "url", None)
        ident = f"n{start + len(out)}"
        out.append(Item(
            id=ident, kind="news", label=title, date=when, source=source,
            url=url if url and url.startswith("http") else None,
            shown={"id": ident, "kind": "news", "title": title, "source": source or "",
                   "published": when or "", "summary": _clean(getattr(article, "summary", None), SUMMARY_CHARS)},
        ))
    return out


def move_item(move: today.Move) -> Optional[Item]:
    if move.price is None:
        return None
    shown = {
        "id": "m1", "kind": "move", "symbol": move.symbol,
        "session_date": move.session_date.isoformat() if move.session_date else "",
        "price": round(move.price, 2),
        "previous_close": round(move.previous_close, 2) if move.previous_close else None,
        "move_pct": _pct(move.move_pct),
        "normal_day_pct": _pct(move.range_pct),
        "normal_day_sessions": move.range_sessions,
        "times_a_normal_day": round(move.ratio, 1) if move.ratio is not None else None,
    }
    label = f"{move.symbol} today's move against a normal day"
    return Item(id="m1", kind="move", label=label, shown=shown,
                date=move.session_date.isoformat() if move.session_date else None)


def closes_item(symbol: str, bars: Sequence[today.Bar]) -> Optional[Tuple[Item, Dict[str, Any]]]:
    tail = list(bars)[-CLOSES:]
    if len(tail) < 2:
        return None
    points = [{"date": b.day.isoformat(), "close": round(b.close, 2)} for b in tail]
    item = Item(
        id="c1", kind="closes", label=f"{symbol} daily closes, last {len(points)} sessions",
        date=points[-1]["date"],
        shown={"id": "c1", "kind": "closes", "symbol": symbol, "closes": [[p["date"], p["close"]] for p in points]},
    )
    return item, {"kind": "closes", "symbol": symbol, "points": points}


def sector_item(ident: str, row: today.SectorRow, weekly: bool) -> Item:
    shown: Dict[str, Any] = {
        "id": ident, "kind": "sector", "etf": row.etf, "name": row.name,
        "as_of": row.as_of.isoformat() if row.as_of else "",
        "return_5d_pct": _pct(row.return_5d),
    }
    if weekly:
        shown["weekly_money_flow"] = [
            {"week_ending": w.week_end.isoformat(), "cmf": round(w.cmf, 2) if w.cmf is not None else None}
            for w in row.weeks
        ]
    label = f"{row.name} sector fund ({row.etf})" + (", five weeks of money flow" if weekly else ", 5-day return")
    return Item(id=ident, kind="sector", label=label, shown=shown,
                date=row.as_of.isoformat() if row.as_of else None)


def sector_picture(row: today.SectorRow) -> Dict[str, Any]:
    return {
        "kind": "sector_flow", "etf": row.etf,
        "weeks": [{"week_ending": w.week_end.isoformat(), "cmf": round(w.cmf, 4) if w.cmf is not None else None}
                  for w in row.weeks],
        "return_5d": row.return_5d,
    }


# ── seams (tests replace these) ──────────────────────────────────────────────


def _now() -> datetime:
    return datetime.now(timezone.utc)


def _quotes():
    from app.services.live_quote_service import live_quote_service
    return live_quote_service


async def _symbol_news(symbol: str) -> List[Any]:
    """The existing per-symbol news cache (15 minutes; a miss is one Alpha
    Vantage call and writes `news_articles`), in its own short session."""
    from app.db.session import SessionLocal
    from app.services.news_article_cache_service import NewsArticleCacheService

    with SessionLocal() as db:
        try:
            return await NewsArticleCacheService().get_articles(symbol, db, limit=NEWS_LIMIT)
        except Exception:
            return []


async def _market_news() -> List[Any]:
    """The home page's market news, through its 15-minute cache."""
    from app.api.routes.market_news import get_market_news

    try:
        return list((await get_market_news(limit=NEWS_LIMIT)).articles)
    except Exception:
        return []


# ── gathering ────────────────────────────────────────────────────────────────


@dataclass
class Stored:
    """What the database gave, read before the session is closed."""
    bars: List[today.Bar] = field(default_factory=list)
    market_last: Optional[date] = None
    sectors: List[today.SectorRow] = field(default_factory=list)


def read_stored(db: Session, subject: Subject, now: datetime) -> Stored:
    stored = Stored(sectors=today.sectors(db, now))
    if subject.symbol:
        through = today.window(now)[1]  # the last completed session
        since = through - timedelta(days=CLOSES * 2 + 10)
        stored.bars = today.load_bars(db, [subject.symbol], since, through).get(subject.symbol, [])
        stored.market_last = today.latest_session(db, today.BENCHMARK)
    return stored


async def gather(subject: Subject, stored: Stored, news_allowed: bool) -> Gathered:
    out = Gathered()
    by_etf = {row.etf: row for row in stored.sectors}
    if subject.symbol:
        sym = subject.symbol
        if news_allowed:
            out.items.extend(news_items(await _symbol_news(sym)))
        else:
            out.note = "News is looked up for S&P 500 companies on the Scout plan."
        quotes = {}
        try:
            quotes = await _quotes().get_quotes([sym])
        except Exception:
            quotes = {}
        move = today.build_moves([sym], {sym: stored.bars}, quotes, stored.market_last)[0]
        m = move_item(move)
        if m:
            out.items.append(m)
        closes = closes_item(sym, stored.bars)
        if closes:
            out.items.append(closes[0])
            out.picture, out.picture_item = closes[1], closes[0].id
        gics = today.sector_of(sym)
        etf = next((e for e, (_, g) in today.SECTOR_BY_ETF.items() if g == gics), None)
        if etf and etf in by_etf and by_etf[etf].as_of:
            out.items.append(sector_item("s1", by_etf[etf], weekly=True))
        return out
    news = news_items(await _market_news())
    out.items.extend(news)
    if subject.sector_etf:
        row = by_etf.get(subject.sector_etf)
        if row and row.as_of:
            out.items.append(sector_item("s1", row, weekly=True))
            out.picture, out.picture_item = sector_picture(row), "s1"
        return out
    for i, row in enumerate([r for r in stored.sectors if r.as_of], start=1):
        out.items.append(sector_item(f"s{i}", row, weekly=False))
    return out


def news_allowed_for(tier: str, symbol: Optional[str]) -> bool:
    """The rule of /api/sentiment/{symbol}/news: Scout reads news for S&P 500
    names only."""
    from app.services.entitlements import TIER_CAPS

    scope = TIER_CAPS.get(tier, TIER_CAPS["scout"]).get("market_pulse_ticker_scope")
    return not symbol or scope != "top_250" or is_sp500(symbol)
