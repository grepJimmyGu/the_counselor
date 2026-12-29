"""Slice L0: what a question is about, read by the model before anything is
fetched.

The model is given the question only (no items, nothing about the user, no
tools) and returns {"tickers": [...], "sources": [...], "metrics": [...]}.
`metrics` (Slice M1) names up to four reported figures from the filings
route's fixed list for the `figures` source; a key not on it is dropped. A ticker is kept only
when it is in the known list; when none is kept, the question goes to
`retrieve.find_subject` as before. Sources outside the fixed menu are dropped,
and an empty choice means every source that applies.

Any failure here (the provider, the JSON, a timeout) falls back silently to
`find_subject` and the default sources: the answer step still runs.
"""
from __future__ import annotations

import time
from dataclasses import dataclass, field
from typing import Any, Dict, List, Optional

from app.services.ask import retrieve
from app.services.ask.figures import MAX_KEYS, METRICS
from app.services.llm_adapter import LLMAdapterError

# The fixed menu, in the order items are gathered.
SOURCES = retrieve.ALL_STOCK_SOURCES
STOCK_SOURCES = SOURCES
MARKET_SOURCES = ("news", "sector")
MAX_TICKERS = 3
METRIC_KEYS = tuple(key for key, *_ in METRICS)
MAX_OUTPUT_TOKENS = 150
TIMEOUT_SECONDS = 10.0

SYSTEM = (
    "You read a question about US stocks and say what it is about. You fetch nothing and answer nothing. "
    "Reply with a JSON object only: {\"tickers\": [...], \"sources\": [...], \"metrics\": [...]}.\n"
    "tickers: the US exchange ticker of each company the question is about, most important first, at most "
    "three, whether the question names the company, a former name, a product or a brand (Google is GOOGL, "
    "Facebook is META). [] when the question names no company, or only a sector or the market.\n"
    "sources: which of these would answer it, from this list only: "
    "news (recent articles), move (today's price move against a normal day), closes (the last 30 daily "
    "closes), sector (the sector fund's recent return and money flow), finding (what is unusual in the "
    "company's latest quarterly filing), scan (whether the stock's trend or indicators are unusual today, "
    "against its own history), figures (the company's reported figures quarter by quarter: revenue, margins, "
    "cash flow, debt and the like, with changes from a year earlier and four-quarter totals), indicators "
    "(the latest close, the 52-week high and low, returns over 1, 3, 6 and 12 months and the year, the 20-, "
    "50- and 200-day averages, RSI and the other indicators' readings).\n"
    "metrics: for a figures question, up to four keys from this list only, the figures the question is "
    "about: " + "; ".join(f"{key} ({label})" for key, label, *_ in METRICS) + ". [] when no figure is named "
    "or the question is not about reported figures.\n"
    "A general question about a company (anything new, how is it doing, what should I know, tell me about "
    "it) returns \"sources\": [], so that every source is looked at. Name sources only for a specific "
    "question (why did it move today: news and move; what did the latest filing show: finding; is free "
    "cash flow declining: figures, with metrics [\"free_cash_flow\"]; is it above its 200-day average or "
    "what is its RSI: indicators). [] when unsure."
)


@dataclass
class Understood:
    tickers: List[str] = field(default_factory=list)   # as the model gave them, upper-cased
    sources: List[str] = field(default_factory=list)   # from the menu only
    metrics: List[str] = field(default_factory=list)   # METRIC_KEYS only, at most MAX_KEYS
    refused: List[str] = field(default_factory=list)   # tickers not in the known list
    ok: bool = False                                     # the model answered with usable JSON
    reason: Optional[str] = None
    tokens_in: int = 0
    tokens_out: int = 0
    ms: int = 0


def messages(question: str) -> List[Dict[str, str]]:
    return [{"role": "system", "content": SYSTEM}, {"role": "user", "content": f"QUESTION: {question}"}]


def _ticker(value: Any) -> Optional[str]:
    if not isinstance(value, str):
        return None
    text = value.strip().upper().lstrip("$")
    # BRK-B and BRK.B are one share; the known list writes the dot.
    if len(text) >= 3 and text[-2] == "-" and text[-1].isalpha():
        text = text[:-2] + "." + text[-1]
    return text if retrieve._SYMBOL.match(text) else None


def parse(data: Any, known: set) -> Understood:
    out = Understood()
    if not isinstance(data, dict):
        out.reason = "reply is not an object"
        return out
    tickers, sources = data.get("tickers"), data.get("sources")
    if not isinstance(tickers, list) or not isinstance(sources, list):
        out.reason = "reply is not {tickers, sources}"
        return out
    out.ok = True
    for raw in tickers[:MAX_TICKERS]:
        sym = _ticker(raw)
        if sym is None:
            continue
        if sym in known:
            if sym not in out.tickers:
                out.tickers.append(sym)
        else:
            out.refused.append(sym)
    out.sources = [s for s in SOURCES if s in {str(x).strip().lower() for x in sources}]
    # Optional: a reply from before M1, or one that leaves it out, has none.
    metrics = data.get("metrics")
    if isinstance(metrics, list):
        named = [str(x).strip().lower() for x in metrics if isinstance(x, str)]
        out.metrics = [k for k in dict.fromkeys(named) if k in METRIC_KEYS][:MAX_KEYS]
    return out


async def understand(question: str, gateway, model: str) -> Understood:
    started = time.monotonic()
    try:
        completion = await gateway.complete_json(
            messages=messages(question), model=model,
            max_completion_tokens=MAX_OUTPUT_TOKENS, timeout_seconds=TIMEOUT_SECONDS,
        )
    except LLMAdapterError as exc:
        out = Understood(reason=f"provider: {str(exc)[:200]}")
    else:
        out = parse(completion.data, retrieve._known())
        out.tokens_in, out.tokens_out = completion.tokens_in, completion.tokens_out
    out.ms = int((time.monotonic() - started) * 1000)
    return out


def subject_for(understood: Understood, question: str, hint: Optional[str],
                names: Dict[str, str]) -> retrieve.Subject:
    """The model's tickers when any is known; otherwise today's rules. The
    company page the question was asked from still comes first."""
    if not understood.tickers:
        return retrieve.find_subject(question, hint, names)
    ordered = list(understood.tickers)
    if hint:
        h = hint.strip().upper()
        if retrieve._SYMBOL.match(h):
            ordered = [h] + [t for t in ordered if t != h]
    return retrieve.Subject(symbol=ordered[0], other_symbols=ordered[1:])


def sources_for(understood: Understood, subject: retrieve.Subject) -> List[str]:
    applies = STOCK_SOURCES if subject.symbol else MARKET_SOURCES
    chosen = [s for s in understood.sources if s in applies]
    return chosen or list(applies)
