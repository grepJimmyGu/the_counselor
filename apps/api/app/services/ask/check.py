"""What a reply must satisfy before anyone sees it.

1. It is {"headline": str, "paragraph": str, "used": [ids]} and every id
   was given (the headline came with Slice M1).
2. No link, and no recommendation or price prediction, in either.
3. Every number in the headline and the paragraph is in the items the
   answer cites under "used" (not in any other item sent): the same value
   allowing for rounding to the decimals written, either sign, a cited year
   or a count of what was cited (sessions, weeks, articles). Numbers spelled
   out ("five weeks") are words, not numbers.
   Dates (Slice M1): a date or time in the text ("Sep 30", "Sep 30, 2026",
   "30 September", "2026-09-30", "10:35") passes when a cited item has that
   date or time, and its digits are then not numbers to check. Before M1 a
   bare whole number passed when it was any day, month or year of any cited
   date, so "30" passed on any month-end.
   Units (Slice M1): only a number written as a percentage ("4%", "4
   percent") may match an item's fraction times 100 (0.04); a plain number
   or a dollar amount must match a value as the item gives it. Before M1 any
   number could match a value times 100, so a plain "62" passed on a share
   of 0.62 and the big M1 items would have let most numbers through.
4. Length: the headline at most HEADLINE_CHARS, the paragraph at most
   MAX_PARAGRAPH_CHARS (the instruction asks for 20 and 70 words).

A reply that fails is withheld; the reason is logged.
"""
from __future__ import annotations

import json
import re
from dataclasses import dataclass, field
from typing import Iterable, List, Optional, Set

from app.services.ask.retrieve import Item

# About ten characters a word, as before M1 (120 words, 1200 characters).
MAX_PARAGRAPH_CHARS = 700
HEADLINE_CHARS = 200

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
    headline: Optional[str] = None
    used: List[str] = field(default_factory=list)
    reason: Optional[str] = None


_DATE_LIKE = re.compile(r"^\d{4}-\d{2}-\d{2}(?:[T ][\d:.]+)?(?:Z|[+-]\d{2}:?\d{2})?$")
_ITEM_DATE = re.compile(r"^(\d{4})-(\d{2})-(\d{2})(?:[T ](\d{2}):(\d{2}))?")
_MONTHS = ("jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec")
_MONTH = r"(jan|feb|mar|apr|may|jun|jul|aug|sep|sept|oct|nov|dec)[a-z]*\.?"
_TEXT_ISO = re.compile(r"\b(\d{4})-(\d{2})-(\d{2})\b")
_TEXT_MONTH_DAY = re.compile(r"\b" + _MONTH + r"\s+(\d{1,2})(?:st|nd|rd|th)?\b(?:,?\s+(\d{4})\b)?", re.IGNORECASE)
_TEXT_DAY_MONTH = re.compile(r"\b(\d{1,2})(?:st|nd|rd|th)?\s+(?:of\s+)?" + _MONTH + r"(?:,?\s+(\d{4})\b)?",
                             re.IGNORECASE)
_TEXT_TIME = re.compile(r"\b(\d{1,2}):(\d{2})\b")


@dataclass
class _Supported:
    values: Set[float] = field(default_factory=set)       # as the items give them
    shares: Set[float] = field(default_factory=set)       # values times 100, for "n%" only
    dates: Set[tuple] = field(default_factory=set)         # (year, month, day) of cited dates
    times: Set[tuple] = field(default_factory=set)         # (hour, minute) of cited times
    years: Set[float] = field(default_factory=set)


def _walk(value, found: _Supported) -> None:
    if isinstance(value, dict):
        for v in value.values():
            _walk(v, found)
    elif isinstance(value, list):
        if value and all(isinstance(v, list) or isinstance(v, dict) for v in value):
            found.values.add(float(len(value)))  # a count of what the item holds
        for v in value:
            _walk(v, found)
    elif isinstance(value, bool) or value is None:
        return
    elif isinstance(value, (int, float)):
        v = abs(float(value))
        found.values.add(v)
        found.shares.add(v * 100)
    elif isinstance(value, str):
        if _DATE_LIKE.match(value):
            m = _ITEM_DATE.match(value)
            y, mo, d = int(m.group(1)), int(m.group(2)), int(m.group(3))
            found.dates.add((y, mo, d))
            found.years.add(float(y))
            if m.group(4):
                found.times.add((int(m.group(4)), int(m.group(5))))
        else:
            for t in _ITEM_NUMBER.findall(value):
                found.values.add(abs(float(t)))


def _month(word: str) -> int:
    return _MONTHS.index(word.lower()[:3]) + 1


def _strip_cited_dates(text: str, found: _Supported) -> str:
    """Blank out each date or time in the text that a cited item has; one
    that no cited item has is left, so its digits are checked as numbers."""
    month_days = {(m, d) for _, m, d in found.dates}

    def known(year: Optional[str], month: int, day: int) -> bool:
        return (int(year), month, day) in found.dates if year else (month, day) in month_days

    def iso(m):
        return " " if (int(m.group(1)), int(m.group(2)), int(m.group(3))) in found.dates else m.group(0)

    def month_day(m):
        return " " if known(m.group(3), _month(m.group(1)), int(m.group(2))) else m.group(0)

    def day_month(m):
        return " " if known(m.group(3), _month(m.group(2)), int(m.group(1))) else m.group(0)

    def clock(m):
        h, mi = int(m.group(1)), int(m.group(2))
        return " " if (h, mi) in found.times or ((h + 12) % 24, mi) in found.times else m.group(0)

    for pattern, keep in ((_TEXT_ISO, iso), (_TEXT_MONTH_DAY, month_day), (_TEXT_DAY_MONTH, day_month),
                          (_TEXT_TIME, clock)):
        text = pattern.sub(keep, text)
    return text


def unsupported_numbers(paragraph: str, cited: List[Item]) -> List[str]:
    """Numbers in the text that no cited item supports. A percentage may
    match a value or a fraction times 100; a dollar amount or a plain number
    must match a value. A date or time a cited item has is not a number; a
    bare whole number may also be a cited year."""
    found = _Supported(values={float(len(cited)), float(sum(1 for i in cited if i.kind == "news"))})
    for item in cited:
        _walk(item.shown, found)
    text = _strip_cited_dates(_NAMED.sub(" ", paragraph), found)
    values, shares, years = found.values, found.shares, found.years
    missing: List[str] = []
    for m in _NUMBER.finditer(text):
        whole, frac = m.group(1).replace(",", ""), m.group(2) or ""
        value = float(whole + frac)
        decimals = len(frac) - 1 if frac else 0
        tolerance = 0.5 * 10 ** (-decimals) + 1e-9
        percent = bool(m.group(3))
        plain = not frac and not percent and not m.group(0).startswith("$")
        if any(abs(value - v) <= tolerance for v in values):
            continue
        if percent and any(abs(value - v) <= tolerance for v in shares):
            continue
        if plain and value in years:
            continue
        missing.append(m.group(0).strip())
    return missing


def check(reply: dict, given: List[Item]) -> Verdict:
    if not isinstance(reply, dict):
        return Verdict("rejected", reason="reply is not {headline, paragraph, used}")
    headline = reply.get("headline")
    paragraph = reply.get("paragraph")
    used = reply.get("used")
    if (not isinstance(headline, str) or not isinstance(paragraph, str) or not isinstance(used, list)
            or not all(isinstance(u, str) for u in used)):
        return Verdict("rejected", reason="reply is not {headline, paragraph, used}")
    headline, paragraph = headline.strip(), paragraph.strip()
    if not paragraph:
        return Verdict("rejected", reason="empty paragraph")
    if not headline:
        return Verdict("rejected", reason="empty headline")
    if len(headline) > HEADLINE_CHARS:
        return Verdict("rejected", reason=f"headline is {len(headline)} characters")
    by_id = {item.id: item for item in given}
    unknown = [u for u in used if u not in by_id]
    if unknown:
        return Verdict("rejected", reason=f"cites ids it was not given: {unknown}")
    if len(paragraph) > MAX_PARAGRAPH_CHARS:
        return Verdict("rejected", reason=f"paragraph is {len(paragraph)} characters")
    both = headline + "\n" + paragraph
    if _URL.search(both):
        return Verdict("rejected", reason="answer contains a link")
    for pattern in _ADVICE:
        hit = pattern.search(both)
        if hit:
            return Verdict("rejected", reason=f"advice or prediction: {hit.group(0)!r}")
    ordered = list(dict.fromkeys(used))
    cited = [by_id[u] for u in ordered]
    missing = unsupported_numbers(headline, cited) + unsupported_numbers(paragraph, cited)
    if missing:
        return Verdict("rejected", reason=f"numbers not in the cited items: {missing}")
    if not ordered:
        return Verdict("nothing_found", paragraph=paragraph, headline=headline)
    return Verdict("answered", paragraph=paragraph, headline=headline, used=ordered)
