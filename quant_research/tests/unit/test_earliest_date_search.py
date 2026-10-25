"""Validates the earliest-available-date binary search against a mock
MT5 module with a KNOWN synthetic cutoff, before trusting it against
the real broker for a multi-year download.

The mock also reproduces the real, empirically-observed MT5 behavior
that motivated _has_data_near's >=2-distinct-timestamps check: a query
entirely outside real history does NOT return None/empty, it returns a
single placeholder bar (verified directly against a live Tickmill
account on 2026-08-10, where every out-of-range probe returned exactly
1 bar rather than 0).
"""
from datetime import datetime, timedelta

import numpy as np

from quant_research.data.mt5_downloader import find_earliest_available_date, _has_data_near
from quant_research.core.timeframe import Timeframe

_DTYPE = [("time", "i8"), ("open", "f8"), ("high", "f8"), ("low", "f8"), ("close", "f8")]


def _bars_array(epoch_times: list[int]) -> np.ndarray:
    arr = np.zeros(len(epoch_times), dtype=_DTYPE)
    arr["time"] = epoch_times
    return arr


class _FakeMT5:
    """Below cutoff: returns a single placeholder bar timestamped at
    probe_date (mirrors the real "nearest match" behavior). At/after
    cutoff: returns multiple distinct real bars within the window.
    """
    TIMEFRAME_M1 = "M1"

    def __init__(self, cutoff: datetime):
        self.cutoff = cutoff
        self.calls = 0

    def copy_rates_range(self, symbol, tf, date_from, date_to):
        self.calls += 1
        if date_to <= self.cutoff:
            return _bars_array([int(date_from.timestamp())])   # single placeholder bar, not real data
        window_start = max(date_from, self.cutoff)
        span_minutes = max(1, int((date_to - window_start).total_seconds() // 60))
        base = int(window_start.timestamp())
        return _bars_array([base + i * 60 for i in range(min(span_minutes, 5))])

    def last_error(self):
        return (0, "ok")


def test_placeholder_single_bar_is_not_mistaken_for_real_data():
    cutoff = datetime(2026, 4, 29)
    fake = _FakeMT5(cutoff)
    # A probe deep before the cutoff returns exactly 1 (placeholder) bar.
    assert fake.copy_rates_range("X", "M1", datetime(2020, 1, 1), datetime(2020, 1, 3)).shape[0] == 1
    assert _has_data_near("X", "M1", datetime(2020, 1, 1), fake, probe_days=2) is False
    assert _has_data_near("X", "M1", cutoff, fake, probe_days=2) is True


def test_finds_exact_requested_start_when_data_already_there():
    cutoff = datetime(2019, 1, 1)
    fake = _FakeMT5(cutoff)
    result = find_earliest_available_date("X", Timeframe.M1, datetime(2020, 1, 1), fake, search_end=datetime(2026, 1, 1))
    assert result.earliest_found == datetime(2020, 1, 1)
    assert result.truncated is False
    assert fake.calls == 1   # single probe confirms data exists at the requested start -- no search needed


def test_finds_truncated_cutoff_via_binary_search():
    cutoff = datetime(2023, 3, 17, 8, 0)
    fake = _FakeMT5(cutoff)
    result = find_earliest_available_date("X", Timeframe.M1, datetime(2020, 1, 1), fake, search_end=datetime(2026, 1, 1))
    assert result.truncated is True
    assert result.earliest_found is not None
    # Precision is bounded by probe_days (default 2): the result can be
    # up to that much EARLIER than the true cutoff (safe direction --
    # never later, never skips real data) but no more.
    assert result.earliest_found <= cutoff
    assert (cutoff - result.earliest_found) <= timedelta(days=3)   # probe_days(2) + 1-day binary-search residual
    # Efficient: log2(days between 2020 and 2026 ~= 2192) ~= 12 iterations, not thousands of daily probes.
    assert fake.calls < 20


def test_no_data_anywhere_returns_none():
    fake = _FakeMT5(datetime(2027, 1, 1))   # cutoff is AFTER search_end -- no data in range at all
    result = find_earliest_available_date("X", Timeframe.M1, datetime(2020, 1, 1), fake, search_end=datetime(2026, 1, 1))
    assert result.earliest_found is None
    assert result.truncated is True
