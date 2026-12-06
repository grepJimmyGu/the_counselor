"""Trade-reminder email (revamp B2).

Sent by the trade monitor when a watched trade reaches its entry, or an
entered one its give-up price or target. It describes what the price did and
when, restates the user's own plan, and says Livermore has placed nothing. It
never tells the user to buy or sell.

The time the price was reached leads the message: bars arrive about fifteen
minutes late, and the monitor may find a crossing hours old (it was off, or
the crossing was at the open), so "just reached" would be untrue.
"""
from __future__ import annotations

import html as _html
import os
from dataclasses import dataclass
from datetime import datetime
from typing import Optional

from app.models.user import User

CAN_SPAM_ADDRESS = os.environ.get(
    "CAN_SPAM_ADDRESS",
    "Livermore Alpha · [Update CAN_SPAM_ADDRESS env var before launch] · USA",
)

# What reached what, in words.
_WHAT = {
    "entry": "your entry",
    "give_up": "your give-up price",
    "target": "your target",
}


@dataclass
class TradeReminder:
    symbol: str
    key: str                   # entry | give_up | target
    level: float               # the price that was reached
    # When: the bar's start, New York time, naive.
    reached_at_et: datetime
    entry: float
    give_up: float
    target: float
    quantity: Optional[int]
    instrument: str            # shares | call | put
    option_label: Optional[str]  # "$125 put, Jan 15"
    entered: bool


def when(reached_at_et: datetime) -> str:
    """"10:35 ET on Dec 8"."""
    return f"{reached_at_et.strftime('%-H:%M')} ET on {reached_at_et.strftime('%b %-d')}"


def title(r: TradeReminder) -> str:
    """"NVDA reached your entry, $138.81, at 10:35 ET on Dec 8"."""
    return f"{r.symbol} reached {_WHAT[r.key]}, ${r.level:,.2f}, at {when(r.reached_at_et)}"


def body(r: TradeReminder) -> str:
    size = ""
    if r.quantity:
        unit = "share" if r.instrument == "shares" else "contract"
        size = f"{r.quantity:,} {unit}{'s' if r.quantity != 1 else ''}"
        if r.option_label:
            size += f" of the {r.option_label}"
        size += ", "
    elif r.option_label:
        size = f"the {r.option_label}, "
    plan = (
        f"Your plan: {size}entered at ${r.entry:,.2f}" if r.entered
        else f"Your plan: {size}entering at ${r.entry:,.2f}"
    )
    plan += f", giving up at ${r.give_up:,.2f}, with a target of ${r.target:,.2f}."
    # Stock prices; a call or put is judged on the stock, as the trade screen is.
    return f"{plan} Prices are about 15 minutes delayed. Livermore has placed nothing."


def render(user: User, r: TradeReminder) -> dict:
    site_url = os.environ.get("NEXT_PUBLIC_SITE_URL", "https://livermorealpha.com")
    settings_url = f"{site_url}/account/notifications"
    subject = title(r)
    text_body = body(r)
    text = f"""{subject}

{text_body}

This is a reminder you set by watching this trade in Livermore. To stop it, close the trade in the app.
Not investment advice. Past prices do not say what prices will do.
Email settings: {settings_url}
{CAN_SPAM_ADDRESS}
"""
    esc = _html.escape
    html = f"""<div style="font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',sans-serif;max-width:560px;margin:0 auto;color:#10161a">
  <p style="font-size:18px;font-weight:600;margin:0 0 12px">{esc(subject)}</p>
  <p style="font-size:15px;line-height:1.5;margin:0 0 16px">{esc(text_body)}</p>
  <p style="font-size:12px;color:#64748b;line-height:1.5;margin:24px 0 0">
    This is a reminder you set by watching this trade in Livermore. To stop it, close the trade in the app.<br>
    Not investment advice. Past prices do not say what prices will do.<br>
    <a href="{esc(settings_url)}" style="color:#64748b">Email settings</a> · {esc(CAN_SPAM_ADDRESS)}
  </p>
</div>"""
    return {"subject": subject, "html": html, "text": text}
