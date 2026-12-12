"""The reminder e-mail's plan sentence (revamp H3, R66).

A holding's `entry` is only the price when its two prices were set, so it is
never said as an entry; its cost is the broker's and is said only when the
broker gave one. And (fixed with H3) a considered trade recorded as placed
says the price the user entered at, not the planned entry.
"""
from __future__ import annotations

from datetime import datetime

from app.emails.trade_reminder import TradeReminder, body
from app.jobs.trade_monitor_job import keys_for
from app.models.trade_plan import TradePlan


def _reminder(**overrides) -> TradeReminder:
    base = dict(symbol="MSFT", key="give_up", level=140.0, reached_at_et=datetime(2026, 12, 14, 10, 35),
                entry=150.0, give_up=140.0, target=180.0, quantity=120, instrument="shares",
                option_label=None, entered=True)
    base.update(overrides)
    return TradeReminder(**base)


def test_a_holding_says_what_is_held_and_its_cost_never_an_entry() -> None:
    text = body(_reminder(holding=True, entered_price=100.0))
    assert "Your plan for the 120 shares you recorded as held (average cost $100.00 at your broker): giving up at $140.00, with a target of $180.00." in text
    assert "entered at" not in text and "entering at" not in text and "$150.00" not in text


def test_a_holding_with_no_cost_from_the_broker_says_none() -> None:
    text = body(_reminder(holding=True, entered_price=None))
    assert "Your plan for the 120 shares you recorded as held: giving up at $140.00" in text
    assert "average cost" not in text


def test_REGRESSION_a_placed_trade_says_the_price_it_was_entered_at() -> None:
    """Symptom: the e-mail for a trade recorded as placed at $139.05 said
    "entered at $138.81", the planned entry. Cause: `body` printed `entry`
    for every in-trade reminder. Fixed with H3: the recorded price when
    there is one."""
    text = body(_reminder(symbol="NVDA", entry=138.81, give_up=124.30, target=171.22, quantity=26,
                          entered_price=139.05))
    assert "entered at $139.05" in text and "$138.81" not in text
    # A watched trade still says its planned entry.
    assert "entering at $138.81" in body(_reminder(symbol="NVDA", entry=138.81, give_up=124.30,
                                                    target=171.22, entered=False))


def test_the_monitor_never_watches_a_holding_for_an_entry() -> None:
    row = TradePlan(state="in_trade", origin="holding", instrument="shares")
    assert keys_for(row) == ("give_up", "target")
