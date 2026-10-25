"""CSVProvider: DataProvider backed by local CSV files (module "future"
in the multi-provider task -- kept genuinely functional, not a bare
stub, since a working minimal version costs little and the interface
contract is already fully specified by DataProvider).

Expected file layout: one CSV per (symbol, timeframe), located at
`{root}/{symbol}/{timeframe}.csv`, with columns
`time,open,high,low,close,volume[,spread]` -- `time` parseable by
pandas.to_datetime. This is a deliberately simple, documented
convention rather than an attempt to auto-detect arbitrary CSV shapes.
"""
from __future__ import annotations

from datetime import datetime
from pathlib import Path

import numpy as np
import pandas as pd

from quant_research.core.bar_data import NativeSeries
from quant_research.core.timeframe import Timeframe
from quant_research.data.providers.base import DataProvider, ProviderSymbolInfo


class CSVProvider(DataProvider):
    name = "csv"

    def __init__(self, root: str | Path):
        self.root = Path(root)

    def _path(self, symbol: str, tf: Timeframe) -> Path:
        return self.root / symbol / f"{tf.value}.csv"

    def symbol_info(self, symbol: str) -> ProviderSymbolInfo:
        # File mtime doubles as a cheap, correct cache-version signal:
        # if the source CSV changes, the cache key changes with it.
        any_file = next(iter(self.root.glob(f"{symbol}/*.csv")), None)
        version = f"csv_{int(any_file.stat().st_mtime)}" if any_file else "csv_missing"
        return ProviderSymbolInfo(symbol=symbol, provider=self.name, dataset_version=version)

    def download_bars(self, symbol: str, tf: Timeframe, date_from: datetime, date_to: datetime) -> NativeSeries:
        path = self._path(symbol, tf)
        if not path.exists():
            raise FileNotFoundError(
                f"No CSV found for {symbol} {tf.value} at {path}. Expected layout: "
                f"{{root}}/{{symbol}}/{{timeframe}}.csv with columns time,open,high,low,close,volume[,spread]."
            )
        df = pd.read_csv(path)
        df["time"] = pd.to_datetime(df["time"])
        mask = (df["time"] >= pd.Timestamp(date_from)) & (df["time"] < pd.Timestamp(date_to))
        df = df.loc[mask].sort_values("time").reset_index(drop=True)

        if df.empty:
            empty = np.array([])
            return NativeSeries(tf, empty.astype("datetime64[s]"), empty, empty, empty, empty, empty, empty)

        return NativeSeries(
            timeframe=tf,
            time=df["time"].to_numpy(dtype="datetime64[s]"),
            open=df["open"].to_numpy(dtype=float),
            high=df["high"].to_numpy(dtype=float),
            low=df["low"].to_numpy(dtype=float),
            close=df["close"].to_numpy(dtype=float),
            volume=df["volume"].to_numpy(dtype=float),
            spread=df["spread"].to_numpy(dtype=float) if "spread" in df.columns else np.zeros(len(df)),
        )
