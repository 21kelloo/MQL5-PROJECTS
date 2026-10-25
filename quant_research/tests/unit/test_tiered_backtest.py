"""Verifies determine_clock_tiers' dependency-aware bounding: a clock
tier's effective start is the SHALLOWEST of its own coverage and every
other required signal timeframe's coverage -- not just its own. This
is the exact bug scenario found while building this (an M15-clock tier
would otherwise silently run with zero M5 bars and produce zero real
trades for the strategy's Execution Engine).
"""
from datetime import datetime

import numpy as np
import pytest

from quant_research.core import tiered_backtest as tb
from quant_research.core.bar_data import NativeSeries
from quant_research.core.timeframe import Timeframe


def _series(tf: Timeframe, start: str, n: int = 5) -> NativeSeries:
    t = np.datetime64(start, "s") + np.arange(n) * np.timedelta64(tf.minutes, "m")
    z = np.zeros(n)
    return NativeSeries(tf, t, z, z, z, z, z, z)


@pytest.fixture
def fake_cache(monkeypatch):
    """M1 from 2026-04-29, M5 from 2025-03-12, M15 from 2022-05-16 --
    mirrors the real USTEC coverage this was built against."""
    store = {
        Timeframe.M1: _series(Timeframe.M1, "2026-04-29T00:00:00"),
        Timeframe.M5: _series(Timeframe.M5, "2025-03-12T00:00:00"),
        Timeframe.M15: _series(Timeframe.M15, "2022-05-16T00:00:00"),
    }

    def fake_load_series(symbol, tf, spec_version):
        return store.get(tf)

    monkeypatch.setattr(tb.cache, "load_series", fake_load_series)
    return store


def test_m1_tier_bounded_by_own_start_when_deepest_requirement_is_shallower(fake_cache):
    # required_timeframes = [M15, M5]: M1 is clock-only, never required.
    tiers = tb.determine_clock_tiers("USTEC", "v1", [Timeframe.M15, Timeframe.M5],
                                      datetime(2020, 1, 1), datetime(2026, 8, 10))
    assert len(tiers) == 2
    m1_tier = [t for t in tiers if t.clock_tf == Timeframe.M1][0]
    m5_tier = [t for t in tiers if t.clock_tf == Timeframe.M5][0]

    assert m1_tier.date_from == np.datetime64("2026-04-29T00:00:00")
    # M5 tier is bounded by M5's OWN start (2025-03-12), not extended
    # back to M15's deeper 2022-05-16 -- M5 is a required signal
    # timeframe for the M5-clock tier's own dependency check trivially
    # (excluded from "other_required"), but M15 IS in other_required
    # and only goes back to 2022-05-16, which is EARLIER than M5's
    # 2025-03-12, so the max() picks M5's own (shallower) start.
    assert m5_tier.date_from == np.datetime64("2025-03-12T00:00:00")
    assert m5_tier.date_to == m1_tier.date_from


def test_m15_only_clock_never_offered_because_m5_is_required(fake_cache):
    # CLOCK_PREFERENCE doesn't include M15 at all -- this is enforced by
    # design (see module docstring), not just data availability. Confirm
    # no tier ever uses M15 as the clock even though M15 has the deepest
    # raw coverage.
    tiers = tb.determine_clock_tiers("USTEC", "v1", [Timeframe.M15, Timeframe.M5],
                                      datetime(2020, 1, 1), datetime(2026, 8, 10))
    assert all(t.clock_tf != Timeframe.M15 for t in tiers)
    # And critically: no tier reaches back to M15's 2022-05-16 depth,
    # since that would require M15-as-clock (unavailable) to cover the
    # gap where M5 (a hard requirement) has no data.
    assert min(t.date_from for t in tiers) == np.datetime64("2025-03-12T00:00:00")


def test_missing_required_timeframe_disqualifies_a_clock_entirely(monkeypatch):
    store = {
        Timeframe.M1: _series(Timeframe.M1, "2026-04-29T00:00:00"),
        Timeframe.M5: _series(Timeframe.M5, "2025-03-12T00:00:00"),
        # M15 entirely missing from cache.
    }
    monkeypatch.setattr(tb.cache, "load_series", lambda symbol, tf, v: store.get(tf))

    tiers = tb.determine_clock_tiers("USTEC", "v1", [Timeframe.M15, Timeframe.M5],
                                      datetime(2020, 1, 1), datetime(2026, 8, 10))
    # M5-clock tier needs M15 too (required_timeframes includes it) -- with
    # M15 entirely absent, ONLY the M1 tier (which also requires M15!) --
    # wait: M1 tier also requires M15 as other_required, so BOTH clocks
    # are disqualified since M15 is missing entirely.
    assert tiers == []


def test_narrower_requested_range_clips_tiers_correctly(fake_cache):
    tiers = tb.determine_clock_tiers("USTEC", "v1", [Timeframe.M15, Timeframe.M5],
                                      datetime(2025, 6, 1), datetime(2025, 12, 1))
    # Entirely within the M5 tier's depth and before M1 exists -> single M5 tier.
    assert len(tiers) == 1
    assert tiers[0].clock_tf == Timeframe.M5
    assert tiers[0].date_from == np.datetime64("2025-06-01T00:00:00")
    assert tiers[0].date_to == np.datetime64("2025-12-01T00:00:00")
