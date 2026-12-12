"""Trade-reminder email (revamp B2).

Sent by the trade monitor when a watched trade reaches its entry, or an
entered one its give-up price or target, and (B3) when two of the three
signals weighted for the trade's horizon lean against it. It describes what
the price did and when, restates the user's own plan, and says Livermore has
placed nothing. It never tells the user to buy or sell.

The time the price was reached leads the message: bars arrive about fifteen
minutes late, and the monitor may find a crossing hours old (it was off, or
the crossing was at the open), so "just reached" would be untrue. The time
is "around": it is the label of a 5-minute bar, which one provider puts at
the bar's start and the other at its end.
"""
from __future__ import annotations

import html as _html
import os
from dataclasses import dataclass, field
from datetime import date, datetime
from typing import List, Optional, Tuple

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

SIGNALS_AGAINST = "signals_against"


@dataclass
class TradeReminder:
    symbol: str
    key: str                   # entry | give_up | target | signals_against
    level: float               # the price that was reached; 0 for signals
    # When: the 5-minute bar's label, New York time, naive. None for a
    # signals reading made on completed closes only (see `as_of_close`).
    reached_at_et: Optional[datetime]
    entry: float
    give_up: float
    target: float
    quantity: Optional[int]
    instrument: str            # shares | call | put
    option_label: Optional[str]  # "$125 put, Jan 15"
    entered: bool
    # H3: shares already held. Then `entry` is only the price when the two
    # prices were set and is never shown as an entry (R66); `entered_price`
    # is the broker's average cost, or None.
    holding: bool = False
    entered_price: Optional[float] = None
    # signals_against only: the horizon ("short" | "long"), how many of the
    # three lean against, and those signals as (Price tab title, value).
    horizon: Optional[str] = None
    against_count: int = 0
    against: List[Tuple[str, str]] = field(default_factory=list)
    # signals_against on completed closes only: the last close's date.
    as_of_close: Optional[date] = None


def when(reached_at_et: datetime) -> str:
    """"10:35 ET on Dec 8"."""
    return f"{reached_at_et.strftime('%-H:%M')} ET on {reached_at_et.strftime('%b %-d')}"


def title(r: TradeReminder) -> str:
    """"NVDA reached your entry, $138.81, around 10:35 ET on Dec 8", or
    "NVDA: 2 of 3 short-term signals lean against your trade, around 10:35
    ET on Dec 8"."""
    if r.key == SIGNALS_AGAINST:
        moment = (
            f"around {when(r.reached_at_et)}" if r.reached_at_et is not None
            else f"as of the close on {r.as_of_close.strftime('%b %-d')}" if r.as_of_close else "as of the last close"
        )
        return (
            f"{r.symbol}: {r.against_count} of 3 {r.horizon}-term signals lean against your trade, {moment}"
        )
    return f"{r.symbol} reached {_WHAT[r.key]}, ${r.level:,.2f}, around {when(r.reached_at_et)}"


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
    if r.holding:
        # R66: a holding's `entry` is the price when the prices were set, not
        # an entry; its cost is the broker's, and is said only when known.
        # "recorded as held": by the time a reminder goes out some may have
        # been sold; Livermore knows what was recorded, not what is held now.
        held = (
            f"the {r.quantity:,} share{'s' if r.quantity != 1 else ''} you recorded as held" if r.quantity
            else "the shares you recorded as held"
        )
        cost = (
            f" (average cost ${r.entered_price:,.2f} at your broker)" if r.entered_price is not None else ""
        )
        plan = f"Your plan for {held}{cost}: giving up at ${r.give_up:,.2f}, with a target of ${r.target:,.2f}."
    else:
        # The price the user recorded as entered, when there is one: it can
        # differ from the planned entry (fixed with H3; it printed `entry`).
        entered_at = r.entered_price if r.entered_price is not None else r.entry
        plan = (
            f"Your plan: {size}entered at ${entered_at:,.2f}" if r.entered
            else f"Your plan: {size}entering at ${r.entry:,.2f}"
        )
        plan += f", giving up at ${r.give_up:,.2f}, with a target of ${r.target:,.2f}."
    # The monitor's own figure, so the email and the app state one delay.
    from app.jobs.trade_monitor_job import PRICE_DELAY_MINUTES
    delay = (
        "Prices are as of that close." if r.key == SIGNALS_AGAINST and r.reached_at_et is None
        else f"Prices are about {PRICE_DELAY_MINUTES} minutes delayed."
    )
    signals = ""
    if r.key == SIGNALS_AGAINST and r.against:
        signals = "; ".join(f"{name}: {value}" for name, value in r.against) + ". "
    # Stock prices; a call or put is judged on the stock, as the trade screen is.
    return f"{signals}{plan} {delay} Livermore has placed nothing."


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
