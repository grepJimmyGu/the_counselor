"""What a question is about, and the items gathered for it.

Every item has an id the model must cite (n1… news, m1 the move, c1 the
closes, s1… sector funds, f1 the filings finding, x1 the indicator scan, q1
the reported figures, t1 the price and every indicator), a date, and the exact fields the model is shown. Nothing here calls the model.
Which sources are fetched comes from `understand.sources_for` (Slice L0): a
fixed menu, never a fetch the model describes.

Database reads happen first; the session is closed before any network wait
(trap 13). The symbol's news goes through the existing news cache in its own
short session, because a cache miss writes `news_articles`. The scan reads
stored bars in a worker thread with its own session.

A stock's sources are fetched at once. One filings fetch serves f1 and q1,
and one read of the stored prices serves x1 and t1 (Slice M1). Each has
SOURCE_TIMEOUT_SECONDS; one that is missing, fails or is late is left
out and `looked_at` says so: it never fails the answer (Slice L1).
"""
from __future__ import annotations

import asyncio
import logging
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
from app.services.ask.figures import figures_shown
from app.services.ask.indicators import indicators_shown

_log = logging.getLogger("livermore.ask")

NEWS_LIMIT = 8
SOURCE_TIMEOUT_SECONDS = 8.0
SCAN_RUNS_SHOWN = 12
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
    kind: str                     # news | move | closes | sector | finding | scan | figures | indicators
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
    # What was looked at, in plain words, whether or not it answered.
    looked_at: List[str] = field(default_factory=list)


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


def _when(iso: Optional[str]) -> str:
    """The app's date style, "Oct 30, 2026", from an ISO date or time."""
    if not iso:
        return ""
    try:
        day = date.fromisoformat(iso[:10])
    except ValueError:
        return iso
    return f"{day.strftime('%b')} {day.day}, {day.year}"


def _unusual_shown(fact: Any) -> Dict[str, Any]:
    return {
        "metric": fact.label, "unit": fact.unit, "sentence": fact.sentence, "gap": fact.gap,
        "latest": fact.value, "a_year_earlier": fact.compared_value,
        "a_year_earlier_period_end": fact.compared_period_end, "extreme": fact.extreme or "",
        "one_quarter_event": fact.event,
    }


def finding_item(analysis: Any) -> Item:
    """`f1`: what the filings route says is unusual in the latest quarter (the
    lead and up to two more), or its "nothing unusual" sentence. The lead's
    figure in each quarter shown is the route's own value, oldest first."""
    latest = analysis.latest
    shown: Dict[str, Any] = {
        "id": "f1", "kind": "finding", "symbol": analysis.symbol, "company": analysis.company_name,
        "quarter": latest.label, "period_end": latest.period_end, "form": latest.form or "",
        "filed": latest.filed or "", "source": "SEC filings (10-Q and 10-K)",
    }
    if analysis.lead is not None:
        shown["lead"] = _unusual_shown(analysis.lead)
        shown["lead"]["by_quarter"] = [
            [q.label, q.period_end, q.values[analysis.lead.key]]
            for q in analysis.quarters if analysis.lead.key in q.values
        ]
        shown["also_unusual"] = [_unusual_shown(f) for f in analysis.also_unusual]
    else:
        shown["nothing_unusual"] = analysis.nothing_unusual or "Nothing in the latest quarter stands out."
    form = latest.form or "filing"
    label = f"{analysis.symbol}'s {form} for {latest.label}" + (f", filed {_when(latest.filed)}" if latest.filed else "")
    url = latest.filing_url if latest.filing_url and latest.filing_url.startswith("http") else None
    return Item(id="f1", kind="finding", label=label, date=latest.filed or latest.period_end,
                source="SEC", url=url, shown=shown)


def _followed_shown(f: Any) -> Optional[Dict[str, Any]]:
    if f is None:
        return None
    return {"days": f.days, "median_change_20_sessions": f.median_20, "median_change_60_sessions": f.median_60,
            "share_higher_after_20_sessions": f.share_higher_20, "share_higher_after_60_sessions": f.share_higher_60}


def scan_item(scan: Any) -> Optional[Item]:
    """`x1`: what the signal-scan route says is unusual today, each reading with
    how rare it is, its earlier runs, and what followed them at 20 and 60
    sessions beside what followed any day; or its "nothing unusual" sentence.
    None when the scan could not run (too little stored history, no prices).

    Each earlier case is sent as its start date only. Its close and later
    changes are left out: they would let many unrelated numbers pass the
    number check, and they invite quoting one past case ("last time it rose
    30%"), which reads as a prediction. What followed is said once, as the
    medians over all earlier cases beside those over any day."""
    if scan.status != "ok" or scan.as_of is None:
        return None
    as_of = scan.as_of.isoformat()
    shown: Dict[str, Any] = {"id": "x1", "kind": "scan", "symbol": scan.symbol, "as_of": as_of,
                             "history_start": scan.first_bar.isoformat() if scan.first_bar else "",
                             # The windows "what followed" is measured over, as values: the
                             # number check reads values, not key names (Slice M1).
                             "followed_over_sessions": [20, 60]}
    readings = []
    for r in scan.items:
        readings.append({
            "indicator": r.label, "value": r.value, "side": r.side, "sentence": r.sentence,
            "share_of_days_at_or_beyond": r.share_of_days, "days_in_history": r.days,
            "earlier_runs": r.earlier_runs,
            "earlier_case_starts": [x.start.isoformat() for x in
                                    sorted(r.runs, key=lambda x: x.start, reverse=True)[:SCAN_RUNS_SHOWN]],
            "after_earlier_cases": _followed_shown(r.followed),
            "after_any_day": _followed_shown(r.baseline),
            "too_few_cases": r.too_few_note or "",
            "record": [r.record_value, r.record_date.isoformat()],
        })
    if readings:
        shown["unusual"] = readings
    else:
        shown["nothing_unusual"] = scan.nothing_unusual or "Nothing about the trend or indicators is unusual."
    return Item(id="x1", kind="scan", label=f"{scan.symbol} trend and indicators against its own history, {_when(as_of)}",
                date=as_of, shown=shown)


def figures_item(analysis: Any, keys: Sequence[str]) -> Item:
    """`q1`: the reported figures asked about, worked out from the filings
    route's values (services/ask/figures.py)."""
    shown = figures_shown(analysis, keys)
    latest = analysis.latest
    label = (f"{analysis.symbol}'s reported figures, {len(analysis.quarters)} quarters to "
             f"{_when(latest.period_end)}")
    return Item(id="q1", kind="figures", label=label, date=latest.filed or latest.period_end, source="SEC",
                shown=shown)


def indicators_item(symbol: str, closes: Sequence[Tuple[date, float]], scan: Any) -> Optional[Item]:
    """`t1`: the close, the 52-week range, returns, the averages and every
    indicator the scan reads (services/ask/indicators.py). None with too few
    stored closes."""
    shown = indicators_shown(symbol, closes, scan)
    if shown is None:
        return None
    label = f"{symbol}'s price, averages and indicators at the close on {_when(shown['as_of'])}"
    return Item(id="t1", kind="indicators", label=label, date=shown["as_of"], shown=shown)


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


async def _filings(symbol: str):
    """The filings route's answer, or None (no SEC data, unknown ticker, the
    SEC unreachable)."""
    from app.api.routes.filings import to_response
    from app.services import sec_company_facts
    from app.services.filing_financials import NoQuarterlyData

    try:
        return to_response(await sec_company_facts.filing_analysis(symbol))
    except (sec_company_facts.UnknownTicker, NoQuarterlyData, sec_company_facts.SecUnavailable):
        return None


def _scan_sync(symbol: str):
    from app.api.routes.signal_scan import cached_scan
    from app.db.session import SessionLocal

    with SessionLocal() as db:
        return cached_scan(db, symbol)


async def _scan(symbol: str):
    """The signal-scan route's answer, read in a worker thread (the scan is
    sync DB and arithmetic)."""
    return await asyncio.to_thread(_scan_sync, symbol)


def _prices_sync(symbol: str) -> Tuple[Any, List[Tuple[date, float]]]:
    """The scan (through the route's cache) and the adjusted closes it reads,
    from one session: (scan, [(date, close)])."""
    from app.api.routes.signal_scan import cached_scan
    from app.db.session import SessionLocal
    from app.services import signal_scan
    from app.services.backtester import technical_signal_providers as tsp

    with SessionLocal() as db:
        scan = cached_scan(db, symbol)
        raw = signal_scan.stored_frame(db, symbol.upper())
    if raw.empty:
        return scan, []
    frame = tsp.adjusted_ohlcv(raw)
    return scan, [(ts.date(), float(c)) for ts, c in zip(frame.index, frame["close"])]


async def _prices(symbol: str):
    """For t1 (and x1 when both are wanted): one worker thread, one scan."""
    return await asyncio.to_thread(_prices_sync, symbol)


async def _in_time(name: str, symbol: str, coro) -> Tuple[str, Any]:
    """("ok", value) | ("late", None) | ("failed", None). A late fetch keeps
    running (shielded) so its cache is warm for the next question."""
    task = asyncio.ensure_future(coro)
    try:
        return "ok", await asyncio.wait_for(asyncio.shield(task), SOURCE_TIMEOUT_SECONDS)
    except asyncio.TimeoutError:
        task.add_done_callback(lambda t: t.cancelled() or t.exception())
        _log.warning("ask_source_late source=%s symbol=%s after_s=%s", name, symbol, SOURCE_TIMEOUT_SECONDS)
        return "late", None
    except Exception as exc:  # a source never fails the answer
        _log.warning("ask_source_failed source=%s symbol=%s error=%s", name, symbol, type(exc).__name__)
        return "failed", None


async def _nothing() -> Any:
    return None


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


ALL_STOCK_SOURCES = ("news", "move", "closes", "sector", "finding", "scan", "figures", "indicators")


async def gather(subject: Subject, stored: Stored, news_allowed: bool,
                 sources: Optional[Sequence[str]] = None, metrics: Sequence[str] = ()) -> Gathered:
    """The items for the chosen sources (all that apply when `sources` is
    None), fetched at once. `metrics`: the figures asked about (q1)."""
    out = Gathered()
    by_etf = {row.etf: row for row in stored.sectors}
    if subject.symbol:
        sym = subject.symbol
        want = set(sources) if sources else set(ALL_STOCK_SOURCES)
        filings_on = bool(want & {"finding", "figures"})
        news_on = "news" in want and news_allowed

        async def quotes():
            try:
                return await _quotes().get_quotes([sym])
            except Exception:
                return {}

        news, quoted, filed, scanned, priced = await asyncio.gather(
            _symbol_news(sym) if news_on else _nothing(),
            quotes() if "move" in want else _nothing(),
            _in_time("filings", sym, _filings(sym)) if filings_on else _nothing(),
            _in_time("scan", sym, _scan(sym)) if "scan" in want and "indicators" not in want else _nothing(),
            _in_time("indicators", sym, _prices(sym)) if "indicators" in want else _nothing(),
        )
        if "indicators" in want:
            state, pair = priced
            scanned = (state, pair[0] if pair else None)
        if news_on:
            articles = news_items(news or [])
            out.items.extend(articles)
            out.looked_at.append(_news_looked(articles, sym))
        elif "news" in want:
            out.note = "News is looked up for S&P 500 companies on the Scout plan."
            out.looked_at.append(f"News for {sym}: not looked up on this plan")
        if "move" in want:
            move = today.build_moves([sym], {sym: stored.bars}, quoted or {}, stored.market_last)[0]
            m = move_item(move)
            if m:
                out.items.append(m)
                out.looked_at.append(f"{sym}'s move on {_when(m.date)} against a normal day")
            else:
                out.looked_at.append(f"{sym}'s move today: no price")
        if "closes" in want:
            closes = closes_item(sym, stored.bars)
            if closes:
                out.items.append(closes[0])
                out.picture, out.picture_item = closes[1], closes[0].id
                out.looked_at.append(f"{sym}'s last {len(closes[1]['points'])} daily closes, "
                                     f"to {_when(closes[0].date)}")
            else:
                out.looked_at.append(f"{sym}'s daily closes: none stored")
        if "sector" in want:
            gics = today.sector_of(sym)
            etf = next((e for e, (_, g) in today.SECTOR_BY_ETF.items() if g == gics), None)
            if etf and etf in by_etf and by_etf[etf].as_of:
                out.items.append(sector_item("s1", by_etf[etf], weekly=True))
                out.looked_at.append(f"The {by_etf[etf].name} sector fund ({etf}), {_when(by_etf[etf].as_of.isoformat())}")
        if "finding" in want:
            state, analysis = filed
            if analysis is not None:
                f = finding_item(analysis)
                out.items.append(f)
                out.looked_at.append(f.label)
            elif state == "late":
                out.looked_at.append(f"{sym}'s latest filing: the SEC didn't answer in time")
            else:
                out.looked_at.append(f"{sym}'s latest filing: no SEC filing data")
        if "scan" in want:
            state, scan = scanned
            x = scan_item(scan) if scan is not None else None
            if x is not None:
                out.items.append(x)
                out.looked_at.append(x.label)
            elif state == "late":
                out.looked_at.append(f"{sym}'s indicator scan: not ready in time")
            else:
                out.looked_at.append(f"{sym}'s indicator scan: too little stored price history")
        if "figures" in want:
            state, analysis = filed
            if analysis is not None:
                q = figures_item(analysis, metrics)
                out.items.append(q)
                out.looked_at.append(q.label)
            elif state == "late":
                out.looked_at.append(f"{sym}'s reported figures: the SEC didn't answer in time")
            else:
                out.looked_at.append(f"{sym}'s reported figures: no SEC filing data (funds and some "
                                     f"companies file none)")
        if "indicators" in want:
            state, pair = priced
            t = indicators_item(sym, pair[1], pair[0]) if pair else None
            if t is not None:
                out.items.append(t)
                out.looked_at.append(t.label)
            elif state == "late":
                out.looked_at.append(f"{sym}'s price and indicators: not ready in time")
            else:
                out.looked_at.append(f"{sym}'s price and indicators: too few stored prices")
        return out
    want = set(sources) if sources else {"news", "sector"}
    if "news" in want:
        news = news_items(await _market_news())
        out.items.extend(news)
        out.looked_at.append(_news_looked(news, None))
    if "sector" not in want:
        return out
    if subject.sector_etf:
        row = by_etf.get(subject.sector_etf)
        if row and row.as_of:
            out.items.append(sector_item("s1", row, weekly=True))
            out.picture, out.picture_item = sector_picture(row), "s1"
            out.looked_at.append(f"The {row.name} sector fund ({row.etf}), {_when(row.as_of.isoformat())}")
        return out
    rows = [r for r in stored.sectors if r.as_of]
    for i, row in enumerate(rows, start=1):
        out.items.append(sector_item(f"s{i}", row, weekly=False))
    if rows:
        out.looked_at.append(f"{len(rows)} sector funds' 5-day returns, {_when(rows[0].as_of.isoformat())}")
    return out


def _news_looked(articles: List[Item], symbol: Optional[str]) -> str:
    whose = f"news for {symbol}" if symbol else "market news"
    if not articles:
        return f"Recent {whose}: none found"
    days = sorted(a.date[:10] for a in articles if a.date)
    span = f", {_when(days[0])} to {_when(days[-1])}" if days and days[0] != days[-1] else \
        (f", {_when(days[0])}" if days else "")
    return f"{len(articles)} {'article' if len(articles) == 1 else 'articles'} of {whose}{span}"


def news_allowed_for(tier: str, symbol: Optional[str]) -> bool:
    """The rule of /api/sentiment/{symbol}/news: Scout reads news for S&P 500
    names only."""
    from app.services.entitlements import TIER_CAPS

    scope = TIER_CAPS.get(tier, TIER_CAPS["scout"]).get("market_pulse_ticker_scope")
    return not symbol or scope != "top_250" or is_sp500(symbol)
