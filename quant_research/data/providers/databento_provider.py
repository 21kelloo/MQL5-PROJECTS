"""DatabentoProvider: DataProvider backed by the official `databento`
Python SDK (Historical client) -- no manual website downloads anywhere
in this path, everything goes through the API.

Schema scope (module 4 of the multi-provider task): natively fetches
OHLCV-1m only, per the current requirement. Coarser timeframes a
strategy needs (M5/M15/M30/H1) are produced by resampling the native
1-minute bars with standard OHLCV aggregation (open=first, high=max,
low=min, close=last, volume=sum). This is NOT the same tradeoff as
mt5_downloader.py's "always native, never resampled" rule -- that rule
existed specifically to guarantee bit-for-bit parity with a live MT5
EA's own broker-side aggregation. There is no such live-EA-parity
concern for Databento/futures research, and M5/M15/etc. bars are
unambiguously and losslessly defined as aggregates of 1-minute bars for
any vendor, so resampling here is standard data engineering, not an
accuracy compromise.

Continuous futures (module 3): symbols like "NQ.c.0" are passed with
stype_in="continuous" so Databento handles the roll logic server-side
-- this provider does not implement its own contract-roll stitching.

Future order flow (module 9): download_schema()/supports_schema() are
overridden here to route through the SAME Historical client for any
schema Databento actually offers (trades, mbp-1, mbo, ...), without
touching download_bars()/NativeSeries at all -- see base.py's
module docstring for why those stay separate from the OHLCV bar path.
"""
from __future__ import annotations

import os
from dataclasses import dataclass
from datetime import datetime
from typing import Optional

import numpy as np

from quant_research.core.bar_data import NativeSeries, resample_native_series
from quant_research.core.bar_data import _RESAMPLE_RULE
from quant_research.core.timeframe import Timeframe
from quant_research.data.providers.base import DataProvider, ProviderSymbolInfo

NATIVE_SCHEMA = "ohlcv-1m"


class DatabentoAuthError(RuntimeError):
    """Raised when no API key is available anywhere (constructor arg,
    DATABENTO_API_KEY env var) -- a genuine blocker distinct from any
    other download failure, so callers/CLIs can give a clear message
    instead of a raw SDK auth exception."""


@dataclass(frozen=True)
class ContinuousFuturesSymbol:
    """Documents the four symbols this task asks to support initially
    (module 3). Any other "<ROOT>.c.<RANK>"-style Databento continuous
    symbol works too -- this is a convenience registry, not a
    restriction enforced anywhere in DatabentoProvider itself."""
    root: str
    databento_symbol: str
    description: str


KNOWN_CONTINUOUS_FUTURES = {
    "NQ": ContinuousFuturesSymbol("NQ", "NQ.c.0", "E-mini Nasdaq-100"),
    "GC": ContinuousFuturesSymbol("GC", "GC.c.0", "Gold"),
    "ES": ContinuousFuturesSymbol("ES", "ES.c.0", "E-mini S&P 500"),
    "CL": ContinuousFuturesSymbol("CL", "CL.c.0", "Crude Oil (WTI)"),
}


class DatabentoProvider(DataProvider):
    name = "databento"

    def __init__(self, api_key: Optional[str] = None, dataset: str = "GLBX.MDP3",
                 stype_in: str = "continuous", client=None):
        """dataset/stype_in are provider-level config (module 7): the
        SAME instance serves every timeframe/symbol requested against
        that one dataset+symbology convention -- switching dataset or
        symbology is a constructor argument, not a code change.
        """
        key = api_key or os.environ.get("DATABENTO_API_KEY")
        if not key and client is None:
            raise DatabentoAuthError(
                "No Databento API key found. Pass api_key=... explicitly or set the "
                "DATABENTO_API_KEY environment variable. Get a key at https://databento.com."
            )
        self.dataset = dataset
        self.stype_in = stype_in

        if client is not None:
            self._client = client
        else:
            import databento as db
            self._client = db.Historical(key=key)

    def symbol_info(self, symbol: str) -> ProviderSymbolInfo:
        # No per-account "contract spec" concept the way MT5 has (see
        # base.py's ProviderSymbolInfo docstring) -- the cache-relevant
        # version is simply which dataset+symbology this data came
        # from, so pointing the same symbol string at a different
        # dataset/stype_in correctly invalidates the cache.
        version = f"{self.dataset}_{self.stype_in}_{NATIVE_SCHEMA}"
        return ProviderSymbolInfo(symbol=symbol, provider=self.name, dataset_version=version)

    def dataset_range(self) -> dict:
        """The dataset's own published available date range -- cheap,
        no-cost metadata call, useful for validating/clamping a
        requested range before spending credits on get_cost()/get_range()."""
        return self._client.metadata.get_dataset_range(self.dataset)

    def estimate_cost(self, symbol: str, tf: Timeframe, date_from: datetime, date_to: datetime) -> float:
        """Databento credits are valuable (module 10) -- this is a free
        metadata call that estimates the cost (USD) of the equivalent
        download BEFORE spending anything, so a caller can decide
        whether a large historical pull is worth it."""
        return self._client.metadata.get_cost(
            dataset=self.dataset, symbols=[symbol], schema=NATIVE_SCHEMA,
            start=date_from, end=date_to, stype_in=self.stype_in,
        )

    def download_bars(self, symbol: str, tf: Timeframe, date_from: datetime, date_to: datetime) -> NativeSeries:
        if tf not in _RESAMPLE_RULE:
            raise ValueError(f"Unsupported timeframe for DatabentoProvider: {tf}")

        native_1m = self._fetch_native_1m_series(symbol, date_from, date_to)
        if tf == Timeframe.M1:
            return native_1m
        # NOTE: this path still costs a full native-1m API fetch for
        # whatever range is requested -- callers downloading MULTIPLE
        # timeframes over the SAME range (e.g. a strategy needing
        # M1+M5+M15) should prefer
        # data.incremental_downloader.download_incremental_multi_timeframe(),
        # which fetches native 1m exactly once and derives every other
        # timeframe from the CACHED series via this same
        # resample_native_series(), at zero additional API cost.
        return resample_native_series(native_1m, tf)

    def _fetch_native_1m_series(self, symbol: str, date_from: datetime, date_to: datetime) -> NativeSeries:
        store = self._client.timeseries.get_range(
            dataset=self.dataset, symbols=[symbol], schema=NATIVE_SCHEMA,
            start=date_from, end=date_to, stype_in=self.stype_in,
        )
        df = store.to_df(price_type="float", pretty_ts=True, tz="UTC")
        if df.empty:
            empty = np.array([])
            return NativeSeries(Timeframe.M1, empty.astype("datetime64[s]"), empty, empty, empty, empty, empty, empty)

        # Databento timestamps are true UTC (tz-aware); stripped to a
        # naive datetime64 for NativeSeries the same shape MT5 uses,
        # keeping the UTC wall-clock value unchanged (NOT converted to
        # broker-local time -- MT5 series are broker-server-time-naive,
        # Databento series are UTC-naive; the two are NOT the same
        # clock and must never be mixed within one MultiTimeframeData
        # backtest run).
        df = df.copy()
        df.index = df.index.tz_localize(None)
        df = df[["open", "high", "low", "close", "volume"]].sort_index()
        return NativeSeries(
            timeframe=Timeframe.M1,
            time=df.index.to_numpy(dtype="datetime64[s]"),
            open=df["open"].to_numpy(dtype=float),
            high=df["high"].to_numpy(dtype=float),
            low=df["low"].to_numpy(dtype=float),
            close=df["close"].to_numpy(dtype=float),
            volume=df["volume"].to_numpy(dtype=float),
            spread=np.zeros(len(df)),   # OHLCV trade bars carry no bid/ask spread; fill model falls back to RunConfig.default_spread_points
        )

    def supports_schema(self, schema: str) -> bool:
        return schema.lower() == NATIVE_SCHEMA or super().supports_schema(schema)

    def download_schema(self, symbol: str, schema: str, date_from: datetime, date_to: datetime):
        """Extension point (module 9): routes any schema Databento
        actually offers (trades, mbp-1, mbo, ohlcv-1s, ohlcv-1d, ...)
        through the same Historical client, returning the raw DBNStore
        for the caller to interpret -- deliberately NOT converted to
        NativeSeries (event-level schemas don't fit an OHLCV bar
        shape), so adding real order-flow research later never requires
        touching this method's contract or the backtest engine.
        """
        return self._client.timeseries.get_range(
            dataset=self.dataset, symbols=[symbol], schema=schema,
            start=date_from, end=date_to, stype_in=self.stype_in,
        )

    def close(self) -> None:
        pass   # Historical client is stateless HTTP; nothing to release
