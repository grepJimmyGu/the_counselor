"""Revamp B3 — the server's weighted signals match the app's.

The app is the reference. `signal_parity.json` holds real adjusted closes
for five stocks and SPY; the app's own test
(`apps/ios/LivermoreKit/Tests/LivermoreKitTests/SignalParityTests.swift`)
writes what `TechnicalRead` makes of them to `signal_parity_expected.json`.
This checks the server's port against that file: every signal's number to
1e-9, every lean, and both horizons' weighted ids and counts.

If the app's arithmetic changes, its test fails until the expected file is
rewritten, and then this fails until the server matches.
"""
from __future__ import annotations

import json
from datetime import date
from pathlib import Path

import pytest

from app.services.technical_read import WEIGHTED, technical_read

FIXTURES = (
    Path(__file__).resolve().parents[2]
    / "ios" / "LivermoreKit" / "Tests" / "LivermoreKitTests" / "Fixtures"
)


def _load():
    fixture = json.loads((FIXTURES / "signal_parity.json").read_text())
    expected = json.loads((FIXTURES / "signal_parity_expected.json").read_text())
    closes = {
        sym: [(date.fromisoformat(d), float(c)) for d, c in rows]
        for sym, rows in fixture["closes"].items()
    }
    return fixture, expected, closes


FIXTURE, EXPECTED, CLOSES = _load()


def test_the_cases_are_the_same_on_both_sides() -> None:
    assert [c["name"] for c in FIXTURE["cases"]] == [c["name"] for c in EXPECTED["cases"]]
    # Five stocks at full length, plus two short histories.
    assert len(EXPECTED["cases"]) == 7


@pytest.mark.parametrize("case", FIXTURE["cases"], ids=lambda c: c["name"])
def test_the_server_reads_the_prices_as_the_app_does(case) -> None:
    want = next(c for c in EXPECTED["cases"] if c["name"] == case["name"])
    closes = CLOSES[case["symbol"]][-case["last"]:]
    read = technical_read(closes, CLOSES[FIXTURE["benchmark"]])
    assert read is not None

    assert read.as_of.isoformat() == want["asOf"]
    assert [s.id for s in read.signals] == [s["id"] for s in want["signals"]]
    assert [s.lean for s in read.signals] == [s["lean"] for s in want["signals"]]
    for got, exp in zip(read.signals, want["signals"]):
        assert abs(got.number - exp["number"]) <= 1e-9, (got.id, got.number, exp["number"])
    for horizon in WEIGHTED:
        up, down = read.counts(horizon)
        assert [s.id for s in read.weighted(horizon)] == want[horizon]["weighted"]
        assert (up, down) == (want[horizon]["up"], want[horizon]["down"])


def test_under_fifty_closes_there_is_no_read() -> None:
    assert technical_read(CLOSES["NVDA"][-49:]) is None
    assert technical_read(CLOSES["NVDA"][-50:]) is not None
