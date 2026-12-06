"""What a reply must satisfy before anyone sees it.

1. It is {"paragraph": str, "used": [ids]} and every id was given.
2. No link, and no recommendation or price prediction.
3. Every number in the paragraph is in the items it cites: the same value
   allowing for rounding to the paragraph's decimals, either sign, a share
   written as a percentage, or a part of a cited date (a day, a month, a
   year) or a count of what was cited (sessions, weeks, articles). Numbers
   spelled out ("five weeks") are words, not numbers.

A reply that fails is withheld; the reason is logged.
"""
from __future__ import annotations

import json
import re
from dataclasses import dataclass, field
from typing import Iterable, List, Optional, Set

from app.services.ask.retrieve import Item

MAX_PARAGRAPH_CHARS = 1200

_URL = re.compile(r"(https?://|www\.)\S+", re.IGNORECASE)
_ADVICE = [
    re.compile(p, re.IGNORECASE) for p in (
        r"\byou (?:should|could|might want to|may want to|ought to)\s+(?:consider\s+)?(?:buy|sell|hold|short|add|trim|exit)",
        r"\bi (?:would |'d )?(?:recommend|suggest|advise)",
        r"\b(?:buy|sell|short)\s+(?:it|now|the stock|shares|this stock)\b",
        r"\bgood (?:time|idea|moment|entry) to (?:buy|sell|get in|get out)",
        r"\bprice target\b",
        r"\b(?:is|looks) (?:a )?(?:buy|sell|strong buy)\b",
        r"\bwill (?:likely |probably )?(?:rise|fall|go up|go down|climb|drop|rebound|recover|hit|reach)\b",
        r"\b(?:is|are) (?:going|set|poised|likely) to (?:rise|fall|go up|go down|climb|drop|rebound)",
    )
]
# Names whose digits are part of a name, not a figure.
_NAMED = re.compile(r"\b(S&P\s?500|S&P|Nasdaq[- ]100|Russell\s?(?:1000|2000|3000)|Dow\s?30|10-K|10-Q|8-K|Q[1-4]|"
                    r"FY\s?\d{2,4}|[A-Z]{1,5}\d+[A-Z]*)\b", re.IGNORECASE)
_NUMBER = re.compile(r"(?<![\w.])\$?(\d{1,3}(?:,\d{3})+|\d+)(\.\d+)?\s?(%|percent)?")
_ITEM_NUMBER = re.compile(r"-?\d+(?:\.\d+)?")


@dataclass
class Verdict:
    status: str                       # answered | nothing_found | rejected
    paragraph: Optional[str] = None
    used: List[str] = field(default_factory=list)
    reason: Optional[str] = None


_DATE_LIKE = re.compile(r"^\d{4}-\d{2}-\d{2}(?:[T ][\d:.]+)?(?:Z|[+-]\d{2}:?\d{2})?$")


def _walk(value, values: Set[float], date_parts: Set[float]) -> None:
    if isinstance(value, dict):
        for v in value.values():
            _walk(v, values, date_parts)
    elif isinstance(value, list):
        if value and all(isinstance(v, list) or isinstance(v, dict) for v in value):
            values.add(float(len(value)))  # a count of what the item holds
        for v in value:
            _walk(v, values, date_parts)
    elif isinstance(value, bool) or value is None:
        return
    elif isinstance(value, (int, float)):
        v = abs(float(value))
        values.update({v, v * 100})  # a share written as a percentage
    elif isinstance(value, str):
        if _DATE_LIKE.match(value):
            date_parts.update(abs(float(t)) for t in _ITEM_NUMBER.findall(value))
        else:
            for t in _ITEM_NUMBER.findall(value):
                v = abs(float(t))
                values.update({v, v * 100})


def unsupported_numbers(paragraph: str, cited: List[Item]) -> List[str]:
    """Numbers in the paragraph that no cited item supports. A percentage or
    a dollar amount must match a value; a bare whole number may also be part
    of a cited date or time (a day, a month, a year, an hour)."""
    text = _NAMED.sub(" ", paragraph)
    values: Set[float] = {float(len(cited)), float(sum(1 for i in cited if i.kind == "news"))}
    date_parts: Set[float] = set()
    for item in cited:
        _walk(item.shown, values, date_parts)
    missing: List[str] = []
    for m in _NUMBER.finditer(text):
        whole, frac = m.group(1).replace(",", ""), m.group(2) or ""
        value = float(whole + frac)
        decimals = len(frac) - 1 if frac else 0
        tolerance = 0.5 * 10 ** (-decimals) + 1e-9
        plain = not frac and not m.group(3) and not m.group(0).startswith("$")
        if any(abs(value - v) <= tolerance for v in values):
            continue
        if plain and value in date_parts:
            continue
        missing.append(m.group(0).strip())
    return missing


def check(reply: dict, given: List[Item]) -> Verdict:
    paragraph = reply.get("paragraph")
    used = reply.get("used")
    if not isinstance(paragraph, str) or not isinstance(used, list) or not all(isinstance(u, str) for u in used):
        return Verdict("rejected", reason="reply is not {paragraph, used}")
    paragraph = paragraph.strip()
    if not paragraph:
        return Verdict("rejected", reason="empty paragraph")
    by_id = {item.id: item for item in given}
    unknown = [u for u in used if u not in by_id]
    if unknown:
        return Verdict("rejected", reason=f"cites ids it was not given: {unknown}")
    if len(paragraph) > MAX_PARAGRAPH_CHARS:
        return Verdict("rejected", reason=f"paragraph is {len(paragraph)} characters")
    if _URL.search(paragraph):
        return Verdict("rejected", reason="paragraph contains a link")
    for pattern in _ADVICE:
        hit = pattern.search(paragraph)
        if hit:
            return Verdict("rejected", reason=f"advice or prediction: {hit.group(0)!r}")
    ordered = list(dict.fromkeys(used))
    cited = [by_id[u] for u in ordered]
    missing = unsupported_numbers(paragraph, cited)
    if missing:
        return Verdict("rejected", reason=f"numbers not in the cited items: {missing}")
    if not ordered:
        return Verdict("nothing_found", paragraph=paragraph)
    return Verdict("answered", paragraph=paragraph, used=ordered)
