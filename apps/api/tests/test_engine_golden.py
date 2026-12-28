"""Slice L5 regression guard: the engine still returns exactly what `main`
returned before `custom_build` exit rules existed.

`fixtures/engine_golden_l5.json` was written by `tests/engine_golden_cases.py`
on main (df3e742), in a commit with no change to `app/`. For every strategy
type the engine runs from prices alone, the four rule-test templates exactly
as the phone sends them (k2-*), and `custom_build` as it was (one rule, AND,
OR, a stop-and-target ladder), the equity curve, the buy-and-hold curve, the
drawdown, every trade, the metrics and the period returns are recorded.
On the machine that wrote the fixture they must be bit for bit the same; on
any other (Linux CI), the same to 1 part in 10^9, with the same trades. Two
platforms do not agree on the last digits of floats, so "identical" across
them would test the platform, not the engine.

The fundamental, news and insider types are not here: they read data
providers, not stored bars, and the change does not touch their branches.
"""
from __future__ import annotations

import asyncio
import json

import pytest

import math
from typing import Any, List

from tests.engine_golden_cases import FIXTURE, environment, fresh_db, run_all

_FIXTURE = json.loads(FIXTURE.read_text())
GOLDEN = _FIXTURE["cases"]
SAME_MACHINE = environment() == _FIXTURE["env"]
REL = 1e-9


@pytest.fixture(scope="module")
def results():
    return asyncio.run(run_all(fresh_db()))


def _differences(got: Any, want: Any, path: str, out: List[str]) -> None:
    if isinstance(want, float) or isinstance(got, float):
        if not (isinstance(got, (int, float)) and isinstance(want, (int, float))
                and math.isclose(got, want, rel_tol=REL, abs_tol=REL)):
            out.append(f"{path}: {got!r} != {want!r}")
    elif isinstance(want, dict) and isinstance(got, dict):
        if set(got) != set(want):
            out.append(f"{path}: keys {sorted(set(got) ^ set(want))}")
        for k in want:
            if k in got:
                _differences(got[k], want[k], f"{path}.{k}", out)
    elif isinstance(want, list) and isinstance(got, list):
        if len(got) != len(want):
            out.append(f"{path}: {len(got)} items != {len(want)}")
        for i, (g, w) in enumerate(zip(got, want)):
            _differences(g, w, f"{path}[{i}]", out)
    elif got != want:
        out.append(f"{path}: {got!r} != {want!r}")


@pytest.mark.parametrize("name", sorted(GOLDEN))
def test_engine_output_matches_main(results, name):
    """Every trade, the metrics and the curves, to 1 part in 10^9, anywhere."""
    want, got = GOLDEN[name], results[name]
    assert "error" not in want and "error" not in got, (want.get("error"), got.get("error"))
    assert got["trades"] == want["trades"]
    out: List[str] = []
    _differences(got["values"], want["values"], name, out)
    assert not out, out[:10]


@pytest.mark.skipif(not SAME_MACHINE, reason=f"exact hashes were written on {_FIXTURE['env']}")
@pytest.mark.parametrize("name", sorted(GOLDEN))
def test_engine_output_is_bit_for_bit_main_on_the_same_machine(results, name):
    assert results[name]["exact"] == GOLDEN[name]["exact"]


def test_every_case_is_in_the_fixture(results):
    assert set(results) == set(GOLDEN)
