"""Provider-agnostic incremental download orchestrator (modules 5, 6,
10 of the multi-provider architecture): cache-first, downloads only
missing dates, merges automatically, never re-fetches history that's
already cached. Works identically for every DataProvider (MT5,
Databento, CSV, ...) since it only ever calls the DataProvider contract
plus data/cache.py -- this is what makes "switching provider = one
config value" true end-to-end, not just at the provider-construction
level. This is the RECOMMENDED entry point for any new historical
pull; it does not replace or modify mt5_downloader.py's own
existing (already-working, already-tested) chunking/caching flow, which
remains available unchanged for existing MT5 call sites.
"""
from __future__ import annotations

from dataclasses import dataclass, field
from datetime import datetime, timedelta
from pathlib import Path
from typing import Callable, Optional

import numpy as np
import pandas as pd

from quant_research.core.bar_data import NativeSeries, resample_native_series
from quant_research.core.timeframe import Timeframe
from quant_research.data import cache
from quant_research.data.providers.base import DataProvider

# Chunk size for a single provider.download_bars() call while filling a
# gap -- keeps each request resumable (a killed process only loses this
# one chunk's progress, not the whole range) and bounds payload/memory
# size for very large multi-year pulls. Provider-internal chunking
# (e.g. MT5's own maxbars-driven _CHUNK_DAYS) still applies beneath
# this; this is an additional, provider-agnostic safety layer.
DEFAULT_CHUNK_DAYS = 365


@dataclass
class IncrementalDownloadReport:
    symbol: str
    timeframe: Timeframe
    provider: str
    already_cached_bars: int
    newly_downloaded_bars: int
    total_bars: int
    chunks_fetched: int
    gap_ranges_filled: list[tuple[datetime, datetime]] = field(default_factory=list)
    skipped_entirely: bool = False   # True if everything requested was already cached -- zero API calls made


def _series_to_df(s: NativeSeries) -> pd.DataFrame:
    return pd.DataFrame({
        "time": s.time, "open": s.open, "high": s.high, "low": s.low,
        "close": s.close, "volume": s.volume, "spread": s.spread,
    })


def _merge_series(existing: Optional[NativeSeries], new_chunks: list[NativeSeries], tf: Timeframe) -> NativeSeries:
    frames = []
    if existing is not None and len(existing):
        frames.append(_series_to_df(existing))
    for c in new_chunks:
        if len(c):
            frames.append(_series_to_df(c))

    if not frames:
        empty = np.array([])
        return NativeSeries(tf, empty.astype("datetime64[s]"), empty, empty, empty, empty, empty, empty)

    df = (pd.concat(frames, ignore_index=True)
          .drop_duplicates(subset="time")
          .sort_values("time")
          .reset_index(drop=True))
    return NativeSeries(
        timeframe=tf,
        time=df["time"].to_numpy(dtype="datetime64[s]"),
        open=df["open"].to_numpy(dtype=float),
        high=df["high"].to_numpy(dtype=float),
        low=df["low"].to_numpy(dtype=float),
        close=df["close"].to_numpy(dtype=float),
        volume=df["volume"].to_numpy(dtype=float),
        spread=df["spread"].to_numpy(dtype=float),
    )


def _gaps_to_fill(cached: Optional[tuple[np.datetime64, np.datetime64]],
                   date_from: datetime, date_to: datetime, tf: Timeframe) -> list[tuple[datetime, datetime]]:
    """Determines the sub-range(s) of [date_from, date_to) NOT already
    covered by the cached (min, max) bar OPEN times: nothing cached (the
    whole range is a gap), cached range starts later than requested
    (an older-history gap), cached range ends earlier than requested
    (a newer/incremental gap -- the "download only today" case).

    `cached_max` is the LAST CACHED BAR's open time, not the coverage
    end -- a bar open at 00:59 on an M1 series covers [00:59, 01:00),
    so actual coverage extends to cached_max + one bar duration. Using
    cached_max directly (without this adjustment) would see a spurious
    one-bar "gap" at the tail on every single call even when fully up
    to date, wasting a provider call every time -- directly working
    against module 10 (minimize API usage), not just a cosmetic bug.

    Deliberately does NOT try to detect gaps WITHIN the cached range --
    weekends/holidays are expected there (see cache.validate_series for
    that concern); treating every such gap as a re-download trigger
    would defeat the entire point of caching for a market that's
    closed most weekends every single week.
    """
    date_from_np = np.datetime64(date_from)
    date_to_np = np.datetime64(date_to)

    if cached is None:
        return [(date_from, date_to)]

    cached_min, cached_max = cached
    coverage_end = cached_max + np.timedelta64(tf.minutes, "m")
    gaps: list[tuple[datetime, datetime]] = []

    if date_from_np < cached_min:
        gaps.append((date_from, pd.Timestamp(cached_min).to_pydatetime()))
    if date_to_np > coverage_end:
        gaps.append((pd.Timestamp(coverage_end).to_pydatetime(), date_to))

    return gaps


def download_incremental(
    provider: DataProvider,
    symbol: str,
    tf: Timeframe,
    date_from: datetime,
    date_to: datetime,
    dataset_version: Optional[str] = None,
    cache_dir: Path = cache.DEFAULT_CACHE_DIR,
    chunk_days: int = DEFAULT_CHUNK_DAYS,
    on_progress: Optional[Callable[[datetime, datetime, int], None]] = None,
) -> IncrementalDownloadReport:
    """THE entry point every provider should go through for a
    historical pull. Checks the cache first; if the requested range is
    already fully covered, makes ZERO provider calls (module 10: credit
    optimization is not an afterthought, it's the first branch).
    Otherwise fetches ONLY the missing sub-range(s), in resumable
    chunks -- each chunk is merged and saved to cache immediately after
    it downloads, so a killed process resumes from the last completed
    chunk on the next run instead of restarting from date_from.
    """
    if dataset_version is None:
        dataset_version = provider.symbol_info(symbol).dataset_version

    existing = cache.load_series(symbol, tf, dataset_version, cache_dir)
    cached_bounds = cache.cached_range(symbol, tf, dataset_version, cache_dir)
    gaps = _gaps_to_fill(cached_bounds, date_from, date_to, tf)

    if not gaps:
        n = len(existing) if existing is not None else 0
        return IncrementalDownloadReport(
            symbol=symbol, timeframe=tf, provider=provider.name,
            already_cached_bars=n, newly_downloaded_bars=0, total_bars=n,
            chunks_fetched=0, gap_ranges_filled=[], skipped_entirely=True,
        )

    already_cached_bars = len(existing) if existing is not None else 0
    newly_downloaded_bars = 0
    chunks_fetched = 0
    step = timedelta(days=chunk_days)

    for gap_from, gap_to in gaps:
        cur = gap_from
        while cur < gap_to:
            nxt = min(cur + step, gap_to)
            chunk = provider.download_bars(symbol, tf, cur, nxt)
            chunks_fetched += 1
            if len(chunk):
                newly_downloaded_bars += len(chunk)
                merged_so_far = _merge_series(cache.load_series(symbol, tf, dataset_version, cache_dir), [chunk], tf)
                cache.save_series(merged_so_far, symbol, dataset_version, cache_dir)
            if on_progress:
                on_progress(cur, nxt, len(chunk))
            cur = nxt

    final = cache.load_series(symbol, tf, dataset_version, cache_dir)
    return IncrementalDownloadReport(
        symbol=symbol, timeframe=tf, provider=provider.name,
        already_cached_bars=already_cached_bars, newly_downloaded_bars=newly_downloaded_bars,
        total_bars=len(final) if final is not None else 0,
        chunks_fetched=chunks_fetched, gap_ranges_filled=gaps, skipped_entirely=False,
    )


def download_incremental_multi_timeframe(
    provider: DataProvider,
    symbol: str,
    timeframes: list[Timeframe],
    date_from: datetime,
    date_to: datetime,
    base_tf: Timeframe = Timeframe.M1,
    dataset_version: Optional[str] = None,
    cache_dir: Path = cache.DEFAULT_CACHE_DIR,
    chunk_days: int = DEFAULT_CHUNK_DAYS,
    on_progress: Optional[Callable[[datetime, datetime, int], None]] = None,
) -> dict[Timeframe, IncrementalDownloadReport]:
    """For providers that only offer a subset of granularities natively
    (Databento: ohlcv-1s/1m/1h/1d only -- see databento_provider.py's
    module docstring), downloads/caches ONLY base_tf via the real
    provider (module 10: this is the single, deliberate place real API
    calls happen), then derives every OTHER requested timeframe by
    resampling the now-fully-cached base_tf series LOCALLY via
    resample_native_series() -- zero additional provider calls, so
    requesting M1+M5+M15 over the same range costs exactly the same as
    requesting M1 alone.

    NOT for MT5: MT5Provider fetches every timeframe natively with its
    own, potentially-different, real per-timeframe history depth (see
    bar_data.py's module docstring on why "always native" matters for
    EA parity) -- forcing MT5 through this function would silently
    throw away that fidelity. Use plain download_incremental() per
    timeframe for MT5 instead; this function is specifically for
    providers whose only real API-backed granularity is base_tf.
    """
    if dataset_version is None:
        dataset_version = provider.symbol_info(symbol).dataset_version

    reports: dict[Timeframe, IncrementalDownloadReport] = {}
    reports[base_tf] = download_incremental(
        provider, symbol, base_tf, date_from, date_to, dataset_version, cache_dir, chunk_days, on_progress,
    )

    base_series = cache.load_series(symbol, base_tf, dataset_version, cache_dir)

    for tf in timeframes:
        if tf == base_tf:
            continue
        derived = resample_native_series(base_series, tf) if base_series is not None else None
        n = len(derived) if derived is not None else 0
        if derived is not None:
            cache.save_series(derived, symbol, dataset_version, cache_dir)
        reports[tf] = IncrementalDownloadReport(
            symbol=symbol, timeframe=tf, provider=provider.name,
            already_cached_bars=0, newly_downloaded_bars=0, total_bars=n,
            chunks_fetched=0, gap_ranges_filled=[], skipped_entirely=False,
        )

    return reports
