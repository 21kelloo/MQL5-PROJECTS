"""Loads cached provider data and slices it into a MultiTimeframeData
window for one walk-forward fold's train or test range. Reuses the
exact same cache/slicing primitives as core/tiered_backtest.py (
data.cache.load_series + core.bar_data.slice_native_series) -- no new
data-loading logic, and the existing backtest engine/cache are
untouched.
"""
from __future__ import annotations

from typing import Callable, Optional

import numpy as np

from quant_research.core.bar_data import MultiTimeframeData, slice_native_series
from quant_research.core.strategy_base import StrategyBase
from quant_research.core.timeframe import Timeframe
from quant_research.data import cache

WindowLoader = Callable[[object, object], Optional[MultiTimeframeData]]


def load_fold_window(strategy_cls: type[StrategyBase], symbol: str, dataset_version: str,
                      clock_tf: Timeframe, date_from, date_to,
                      cache_dir=cache.DEFAULT_CACHE_DIR) -> Optional[MultiTimeframeData]:
    """Builds one MultiTimeframeData window spanning [date_from, date_to)
    from cached series, for whichever clock/required timeframes the
    strategy declares. Returns None if any required series isn't cached
    at all, or the clock has no bars in this window (a genuine "can't
    build this window" signal, not silently returning empty data).
    """
    clock_series = cache.load_series(symbol, clock_tf, dataset_version, cache_dir)
    if clock_series is None:
        return None
    clock_sliced = slice_native_series(clock_series, np.datetime64(date_from), np.datetime64(date_to))
    if len(clock_sliced) == 0:
        return None

    higher = {}
    for tf in strategy_cls.required_timeframes:
        if tf == clock_tf:
            continue
        s = cache.load_series(symbol, tf, dataset_version, cache_dir)
        if s is None:
            return None
        higher[tf] = slice_native_series(s, np.datetime64(date_from), np.datetime64(date_to))

    return MultiTimeframeData(clock_sliced, higher)


class CacheWindowLoader:
    """(date_from, date_to) -> MultiTimeframeData|None, bound to a
    specific symbol/dataset/clock -- the production window loader
    passed to optimization/walk_forward.py. A plain callable class
    (attributes only, no closure) rather than a nested function
    specifically so it is PICKLABLE: cross-fold parallelism
    (run_walk_forward's max_workers > 1) ships this object to each
    worker process, which a closure over local variables cannot do.
    """

    def __init__(self, strategy_cls: type[StrategyBase], symbol: str, dataset_version: str,
                 clock_tf: Timeframe, cache_dir=cache.DEFAULT_CACHE_DIR):
        self.strategy_cls = strategy_cls
        self.symbol = symbol
        self.dataset_version = dataset_version
        self.clock_tf = clock_tf
        self.cache_dir = cache_dir

    def __call__(self, date_from, date_to) -> Optional[MultiTimeframeData]:
        return load_fold_window(self.strategy_cls, self.symbol, self.dataset_version, self.clock_tf,
                                 date_from, date_to, self.cache_dir)


def make_cache_window_loader(strategy_cls: type[StrategyBase], symbol: str, dataset_version: str,
                              clock_tf: Timeframe, cache_dir=cache.DEFAULT_CACHE_DIR) -> WindowLoader:
    """Kept as a separate, injectable callable (rather than the
    walk-forward engine calling load_fold_window directly) so tests can
    substitute a synthetic, in-memory loader with zero cache I/O."""
    return CacheWindowLoader(strategy_cls, symbol, dataset_version, clock_tf, cache_dir)
