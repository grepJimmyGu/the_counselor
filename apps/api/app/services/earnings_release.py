"""The company's own earnings release for the latest quarter (K5a).

Companies announce a quarter's results in an 8-K under Item 2.02, with the
release itself as Exhibit 99.1, usually days before the 10-Q or 10-K. This
finds that filing and the exhibit's address; it never fetches or reads the
release itself, and no figure is taken out of it.

Two SEC sources, both public and key-less (checked against the live service
on 2026-12-27):

  https://data.sec.gov/submissions/CIK##########.json
      the company's recent filings: form, filing date, report date, the
      8-K items ("2.02,9.01"), accession number;
  https://www.sec.gov/Archives/edgar/data/{cik}/{accession}/{accession}-index.html
      one filing's index, which names each document's type (EX-99.1). File
      names do not: NVIDIA's release is `q3fy27pr.htm`.

The functions here are pure (they take the fetched JSON and HTML), so tests
run on stored samples and never on the live service.
"""
from __future__ import annotations

import re
from datetime import date, datetime
from typing import List, Optional

from app.services.filing_financials import EarningsRelease, Quarter

SUBMISSIONS_URL = "https://data.sec.gov/submissions/CIK{cik}.json"
INDEX_URL = "https://www.sec.gov/Archives/edgar/data/{cik_int}/{accession_plain}/{accession}-index.html"

NO_RELEASE = "No 8-K with an earnings release (Item 2.02) was filed for this quarter."
NO_FILING_LIST = "The SEC's list of this company's filings could not be read just now."


def _day(text: Optional[str]) -> Optional[date]:
    try:
        return datetime.strptime((text or "")[:10], "%Y-%m-%d").date()
    except ValueError:
        return None


def index_url(cik: str, accession: str) -> str:
    return INDEX_URL.format(cik_int=int(cik), accession_plain=accession.replace("-", ""), accession=accession)


def find_release_filing(submissions: dict, latest: Quarter) -> Optional[dict]:
    """The 8-K with Item 2.02 for the latest quarter: filed after the quarter
    ended and on or before its 10-Q or 10-K, the latest such. None when the
    company filed none."""
    recent = ((submissions or {}).get("filings") or {}).get("recent") or {}
    forms: List[str] = recent.get("form") or []
    after, through = latest.period_end, latest.filed
    best: Optional[dict] = None
    for i, form in enumerate(forms):
        if form not in ("8-K", "8-K/A"):
            continue
        items = [item.strip() for item in str((recent.get("items") or [""] * len(forms))[i] or "").split(",")]
        if "2.02" not in items:
            continue
        filed = _day(recent["filingDate"][i])
        if filed is None or filed <= after or (through is not None and filed > through):
            continue
        # The original 8-K, not a later amendment, on the latest date.
        key = (filed, form == "8-K")
        if best is None or key > (best["filed"], best["form"] == "8-K"):
            best = {"filed": filed, "form": form, "accession": recent["accessionNumber"][i]}
    return best


_ROW = re.compile(r"<tr[^>]*>(.*?)</tr>", re.IGNORECASE | re.DOTALL)
_HREF = re.compile(r'href="(/Archives/edgar/data/[^"]+)"', re.IGNORECASE)
_TYPE_991 = re.compile(r"<td[^>]*>\s*EX-99\.1\s*</td>", re.IGNORECASE)


def exhibit_from_index(html: Optional[str]) -> Optional[str]:
    """The address of the document the filing index types EX-99.1, or None."""
    for row in _ROW.findall(html or ""):
        if _TYPE_991.search(row):
            href = _HREF.search(row)
            if href:
                return "https://www.sec.gov" + href.group(1)
    return None


def build_release(cik: str, filing: dict, latest: Quarter, index_html: Optional[str]) -> EarningsRelease:
    exhibit = exhibit_from_index(index_html)
    days = (latest.filed - filing["filed"]).days if latest.filed else None
    return EarningsRelease(
        filed=filing["filed"], accession=filing["accession"],
        url=exhibit or index_url(cik, filing["accession"]), exhibit_found=exhibit is not None,
        report_form=latest.form, report_filed=latest.filed, days_before_report=days,
    )
