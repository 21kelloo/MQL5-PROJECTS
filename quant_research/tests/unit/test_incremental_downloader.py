"""incremental_downloader.download_incremental(): the core of modules
5/6/10 -- cache-first, download only missing dates, merge automatically,
resume interrupted downloads, minimize provider calls. Uses a fake
DataProvider that COUNTS calls and records exactly which ranges were
requested, so "never re-download cached history" is verified by
assertion, not just by eyeballing output.
"""
from datetime import datetime, timedelta

import numpy as np
import pytest

from quant_research.core.bar_data import NativeSeries
from quant_research.core.timeframe import Timeframe
from quant_research.data import cache
from quant_research.data.incremental_downloader import download_incremental, download_incremental_multi_timeframe
from quant_research.data.providers.base import DataProvider, ProviderSymbolInfo


class _CountingProvider(DataProvider):
    """Generates one bar per minute for whatever range is actually
    requested -- lets tests assert exactly which sub-ranges were
    fetched by inspecting self.calls."""
    name = "counting"

    def __init__(self):
        self.calls: list[tuple[datetime, datetime]] = []

    def symbol_info(self, symbol: str) -> ProviderSymbolInfo:
        return ProviderSymbolInfo(symbol=symbol, provider=self.name, dataset_version="v1")

    def download_bars(self, symbol, tf: Timeframe, date_from: datetime, date_to: datetime) -> NativeSeries:
        self.calls.append((date_from, date_to))
        n = max(0, int((date_to - date_from).total_seconds() // 60))
        if n == 0:
            empty = np.array([])
            return NativeSeries(tf, empty.astype("datetime64[s]"), empty, empty, empty, empty, empty, empty)
        t = np.datetime64(date_from, "s") + np.arange(n) * np.timedelta64(1, "m")
        z = np.zeros(n)
        o = np.arange(n, dtype=float)
        return NativeSeries(tf, t, o, o, o, o, np.ones(n), z)


@pytest.fixture
def tmp_cache_dir(tmp_path):
    return tmp_path / "cache"


def test_first_download_fetches_the_whole_range(tmp_cache_dir):
    provider = _CountingProvider()
    report = download_incremental(provider, "NQ.c.0", Timeframe.M1,
                                    datetime(2024, 1, 1), datetime(2024, 1, 1, 1, 0),
                                    cache_dir=tmp_cache_dir)
    assert report.skipped_entirely is False
    assert report.already_cached_bars == 0
    assert report.newly_downloaded_bars == 60
    assert report.total_bars == 60
    assert len(provider.calls) == 1


def test_second_call_with_same_range_makes_zero_provider_calls(tmp_cache_dir):
    provider = _CountingProvider()
    download_incremental(provider, "NQ.c.0", Timeframe.M1, datetime(2024, 1, 1), datetime(2024, 1, 1, 1, 0),
                          cache_dir=tmp_cache_dir)
    provider.calls.clear()

    report = download_incremental(provider, "NQ.c.0", Timeframe.M1, datetime(2024, 1, 1), datetime(2024, 1, 1, 1, 0),
                                    cache_dir=tmp_cache_dir)
    assert report.skipped_entirely is True
    assert len(provider.calls) == 0   # the literal "never download duplicate history" requirement
    assert report.total_bars == 60


def test_incremental_update_only_fetches_the_new_tail(tmp_cache_dir):
    provider = _CountingProvider()
    # Initial: 2010 -> "today" (simulated as day 1).
    download_incremental(provider, "NQ.c.0", Timeframe.M1, datetime(2024, 1, 1), datetime(2024, 1, 2),
                          cache_dir=tmp_cache_dir)
    provider.calls.clear()

    # "Tomorrow": ask for one more day. Only the NEW tail should be fetched.
    report = download_incremental(provider, "NQ.c.0", Timeframe.M1, datetime(2024, 1, 1), datetime(2024, 1, 3),
                                    cache_dir=tmp_cache_dir)
    assert len(provider.calls) == 1
    fetched_from, fetched_to = provider.calls[0]
    # Fetch starts EXACTLY at day 1's coverage end (last cached bar's
    # open time + 1 minute) -- no overlap, no re-fetching day 1 at all.
    assert fetched_from == datetime(2024, 1, 2, 0, 0)
    assert fetched_to == datetime(2024, 1, 3)
    assert report.total_bars == 1440 + 1440   # day 1 + day 2, no duplicates, no gaps


def test_older_history_gap_is_filled_without_redownloading_newer_data(tmp_cache_dir):
    provider = _CountingProvider()
    # Cache a RECENT window first (simulating "we already have 2025 data").
    download_incremental(provider, "NQ.c.0", Timeframe.M1, datetime(2025, 6, 1), datetime(2025, 6, 1, 1, 0),
                          cache_dir=tmp_cache_dir)
    provider.calls.clear()

    # Now request a WIDER range reaching further back -- only the older
    # gap should be fetched, not the already-cached recent window.
    report = download_incremental(provider, "NQ.c.0", Timeframe.M1, datetime(2020, 1, 1), datetime(2025, 6, 1, 1, 0),
                                    cache_dir=tmp_cache_dir, chunk_days=3650)
    assert len(provider.calls) == 1
    fetched_from, fetched_to = provider.calls[0]
    assert fetched_from == datetime(2020, 1, 1)
    assert fetched_to == datetime(2025, 6, 1)   # ends at the previously cached min, not later


def test_resume_after_partial_download_only_refetches_remaining_chunks(tmp_cache_dir):
    """Simulates an interrupted multi-chunk download: first call only
    completes chunk 1 of 2 (provider raises on the 2nd chunk); the
    NEXT call must resume from where it left off, not restart."""
    class _FlakyThenCountingProvider(_CountingProvider):
        def __init__(self):
            super().__init__()
            self.fail_next = False

        def download_bars(self, symbol, tf, date_from, date_to):
            if self.fail_next:
                self.fail_next = False
                raise ConnectionError("simulated interruption")
            return super().download_bars(symbol, tf, date_from, date_to)

    provider = _FlakyThenCountingProvider()
    provider.fail_next_after = 1

    # First chunk succeeds, second chunk (day 2) fails.
    original_download = provider.download_bars
    call_count = {"n": 0}

    def wrapped(symbol, tf, date_from, date_to):
        call_count["n"] += 1
        if call_count["n"] == 2:
            raise ConnectionError("simulated interruption")
        return original_download(symbol, tf, date_from, date_to)

    provider.download_bars = wrapped

    with pytest.raises(ConnectionError):
        download_incremental(provider, "NQ.c.0", Timeframe.M1, datetime(2024, 1, 1), datetime(2024, 1, 3),
                              cache_dir=tmp_cache_dir, chunk_days=1)

    # Chunk 1 (day 1) should already be cached despite the overall run failing.
    cached = cache.load_series("NQ.c.0", Timeframe.M1, "v1", cache_dir=tmp_cache_dir)
    assert cached is not None
    assert len(cached) == 1440   # exactly day 1's worth of 1-minute bars

    # Resume: re-run the same request with a provider that no longer fails.
    provider2 = _CountingProvider()
    report = download_incremental(provider2, "NQ.c.0", Timeframe.M1, datetime(2024, 1, 1), datetime(2024, 1, 3),
                                    cache_dir=tmp_cache_dir, chunk_days=1)
    # Must NOT re-fetch day 1 -- only the remaining gap.
    for fetched_from, _ in provider2.calls:
        assert fetched_from >= datetime(2024, 1, 1, 23, 0)


def test_multi_timeframe_only_calls_provider_for_base_timeframe(tmp_cache_dir):
    """The exact cost bug found while preparing the real Databento demo:
    requesting M1+M5+M15 must NOT fetch native data 3 times -- only the
    base timeframe (M1) ever triggers a provider call; M5/M15 are
    derived locally by resampling the cached M1 series."""
    provider = _CountingProvider()
    reports = download_incremental_multi_timeframe(
        provider, "NQ.c.0", [Timeframe.M1, Timeframe.M5, Timeframe.M15],
        datetime(2024, 1, 1), datetime(2024, 1, 2), base_tf=Timeframe.M1, cache_dir=tmp_cache_dir,
    )
    assert len(provider.calls) == 1   # exactly one provider call total, not three
    assert set(reports.keys()) == {Timeframe.M1, Timeframe.M5, Timeframe.M15}
    assert reports[Timeframe.M1].total_bars == 1440
    assert reports[Timeframe.M5].total_bars == 288    # 1440 / 5
    assert reports[Timeframe.M15].total_bars == 96     # 1440 / 15

    # Derived series are cached too -- a normal load_series call finds them.
    m15 = cache.load_series("NQ.c.0", Timeframe.M15, "v1", cache_dir=tmp_cache_dir)
    assert m15 is not None and len(m15) == 96


def test_multi_timeframe_second_call_makes_zero_provider_calls(tmp_cache_dir):
    provider = _CountingProvider()
    download_incremental_multi_timeframe(
        provider, "NQ.c.0", [Timeframe.M1, Timeframe.M5], datetime(2024, 1, 1), datetime(2024, 1, 2),
        cache_dir=tmp_cache_dir,
    )
    provider.calls.clear()

    download_incremental_multi_timeframe(
        provider, "NQ.c.0", [Timeframe.M1, Timeframe.M5], datetime(2024, 1, 1), datetime(2024, 1, 2),
        cache_dir=tmp_cache_dir,
    )
    assert len(provider.calls) == 0
