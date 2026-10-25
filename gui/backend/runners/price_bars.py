"""Serves raw OHLC candles for the trade-replay chart. Deliberately NOT
part of the job queue -- this is a plain cached-parquet read + date
slice (data/cache.py's load_series + core/bar_data.py's
slice_native_series, the exact same primitives load_fold_window uses
internally), with no simulation involved, so it returns in well under
a second and doesn't need a background job/progress UI.
"""
from __future__ import annotations

import numpy as np

from quant_research.core.bar_data import slice_native_series
from quant_research.core.timeframe import Timeframe
from quant_research.data import cache as data_cache


def get_price_bars(symbol: str, dataset_version: str, timeframe: str, date_from: str, date_to: str) -> list[dict]:
    series = data_cache.load_series(symbol, Timeframe(timeframe), dataset_version)
    if series is None:
        return []
    sliced = slice_native_series(series, np.datetime64(date_from), np.datetime64(date_to))
    return [
        {
            "time": str(sliced.time[i]),
            "open": float(sliced.open[i]),
            "high": float(sliced.high[i]),
            "low": float(sliced.low[i]),
            "close": float(sliced.close[i]),
            "volume": float(sliced.volume[i]),
        }
        for i in range(len(sliced))
    ]
