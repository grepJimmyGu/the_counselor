"""Slice L5 regression guard: the engine still returns exactly what `main`
returned before `custom_build` exit rules existed.

`fixtures/engine_golden_l5.json` was written by `tests/engine_golden_cases.py`
on main (df3e742), in a commit with no change to `app/`. For every strategy
type the engine runs from prices alone, the four rule-test templates exactly
as the phone sends them (k2-*), and `custom_build` as it was (one rule, AND,
OR, a stop-and-target ladder), the equity curve, the buy-and-hold curve, the
drawdown, every trade, the metrics and the period returns are hashed. The
hashes must be identical: not close, identical.

The fundamental, news and insider types are not here: they read data
providers, not stored bars, and the change does not touch their branches.
"""
from __future__ import annotations

import asyncio
import json

import pytest

from tests.engine_golden_cases import FIXTURE, environment, fresh_db, run_all

_FIXTURE = json.loads(FIXTURE.read_text())
GOLDEN = _FIXTURE["cases"]

# The hashes are of floats: they are identical for the pinned numpy and pandas
# (requirements.txt, what CI and Railway install) and differ in the last digits
# under another pandas. Anywhere else the comparison would say nothing.
pytestmark = pytest.mark.skipif(
    environment() != _FIXTURE["env"],
    reason=f"engine golden hashes are for {_FIXTURE['env']}; this environment has {environment()}",
)


@pytest.fixture(scope="module")
def results():
    return asyncio.run(run_all(fresh_db()))


@pytest.mark.parametrize("name", sorted(GOLDEN))
def test_engine_output_is_identical_to_main(results, name):
    assert "error" not in GOLDEN[name], GOLDEN[name]
    assert results[name] == GOLDEN[name]


def test_every_case_is_in_the_fixture(results):
    assert set(results) == set(GOLDEN)
