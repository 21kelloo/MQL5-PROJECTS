"""Data validation and caching (module 2). Parquet cache keyed by
symbol/timeframe/dataset_version, provider-agnostic: every DataProvider
supplies its own `dataset_version` string (see
data/providers/base.py's ProviderSymbolInfo) so a silently-changed
data source -- a broker contract spec drifting (MT5), or the same
symbol pointed at a different dataset/schema (Databento) -- can never
be mixed with a stale cached series. The cache itself has no idea
which provider produced a given file; it just needs that version key
to change whenever the underlying data source's identity changes.
"""
from __future__ import annotations

from dataclasses import dataclass, field
from pathlib import Path

import numpy as np
import pandas as pd

from quant_research.core.bar_data import NativeSeries
from quant_research.core.timeframe import Timeframe

DEFAULT_CACHE_DIR = Path(__file__).resolve().parents[1] / "data_cache"


def _cache_file(cache_dir: Path, symbol: str, tf: Timeframe, dataset_version: str) -> Path:
    safe_version = dataset_version.replace(":", "-")
    return cache_dir / symbol / f"{tf.value}__{safe_version}.parquet"


def save_series(series: NativeSeries, symbol: str, dataset_version: str, cache_dir: Path = DEFAULT_CACHE_DIR) -> Path:
    path = _cache_file(cache_dir, symbol, series.timeframe, dataset_version)
    path.parent.mkdir(parents=True, exist_ok=True)
    df = pd.DataFrame({
        "time": series.time, "open": series.open, "high": series.high, "low": series.low,
        "close": series.close, "volume": series.volume, "spread": series.spread,
    })
    df.to_parquet(path, index=False)
    return path


def load_series(symbol: str, tf: Timeframe, dataset_version: str, cache_dir: Path = DEFAULT_CACHE_DIR) -> NativeSeries | None:
    path = _cache_file(cache_dir, symbol, tf, dataset_version)
    if not path.exists():
        return None
    df = pd.read_parquet(path)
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


def cached_range(symbol: str, tf: Timeframe, dataset_version: str,
                  cache_dir: Path = DEFAULT_CACHE_DIR) -> tuple[np.datetime64, np.datetime64] | None:
    """Cheap (min, max) bar-time lookup without materializing the full
    series into NativeSeries -- used by the incremental downloader
    (data/incremental_downloader.py) to determine what's already
    covered before deciding what (if anything) still needs downloading.
    Returns None if nothing is cached for this key yet.
    """
    path = _cache_file(cache_dir, symbol, tf, dataset_version)
    if not path.exists():
        return None
    times = pd.read_parquet(path, columns=["time"])["time"].to_numpy(dtype="datetime64[s]")
    if len(times) == 0:
        return None
    return times.min(), times.max()


@dataclass
class ValidationReport:
    timeframe: Timeframe
    n_bars: int
    duplicate_timestamps: int
    non_monotonic: int
    nan_bars: int
    zero_volume_bars: int
    unexplained_gaps: list[tuple[str, str, float]] = field(default_factory=list)   # (from, to, missing_bars)

    @property
    def is_clean(self) -> bool:
        return (self.duplicate_timestamps == 0 and self.non_monotonic == 0
                and self.nan_bars == 0 and not self.unexplained_gaps)


def validate_series(series: NativeSeries, weekend_gap_tolerance_bars: int = 2,
                     max_unexplained_gap_bars: float = 3.0) -> ValidationReport:
    """Trading-calendar-aware gap detection: a gap that falls entirely
    across a Sat/Sun weekend is expected and NOT flagged (otherwise
    every single weekend in a multi-year download would be reported as
    a data problem). Gaps that don't fit that pattern, beyond
    `max_unexplained_gap_bars` worth of missing bars, ARE flagged --
    this is a pragmatic approximation, not a full market-holiday
    calendar; holidays will still show up as flagged (small, expected)
    gaps for the caller to eyeball.
    """
    t = series.time
    n = len(t)
    dup = int(n - len(np.unique(t))) if n else 0
    non_monotonic = int(np.sum(np.diff(t) <= np.timedelta64(0, "s"))) if n > 1 else 0

    fields = [series.open, series.high, series.low, series.close, series.volume]
    nan_bars = int(np.sum(np.any([np.isnan(f) for f in fields], axis=0))) if n else 0
    zero_volume = int(np.sum(series.volume == 0)) if n else 0

    gaps: list[tuple[str, str, float]] = []
    if n > 1:
        tf_minutes = series.timeframe.minutes
        expected_delta = np.timedelta64(tf_minutes, "m")
        diffs = np.diff(t)
        for i, d in enumerate(diffs):
            if d <= expected_delta:
                continue
            gap_start = pd.Timestamp(t[i])
            gap_end = pd.Timestamp(t[i + 1])
            missing_bars = (d / expected_delta) - 1.0
            # Weekend gap: starts Fri or Sat, ends Sun or Mon -> expected, skip.
            if gap_start.dayofweek in (4, 5) and gap_end.dayofweek in (6, 0) and missing_bars > weekend_gap_tolerance_bars:
                continue
            if missing_bars > max_unexplained_gap_bars:
                gaps.append((str(gap_start), str(gap_end), float(missing_bars)))

    return ValidationReport(
        timeframe=series.timeframe, n_bars=n, duplicate_timestamps=dup, non_monotonic=non_monotonic,
        nan_bars=nan_bars, zero_volume_bars=zero_volume, unexplained_gaps=gaps,
    )
