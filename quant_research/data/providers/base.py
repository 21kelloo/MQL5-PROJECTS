"""Abstract data provider interface (module 1, multi-provider
extension). Every provider (MT5, Databento, CSV, ...future ones)
implements this and returns the exact same NativeSeries format the
rest of the framework already consumes -- core/bar_data.py,
core/backtest_engine.py, core/tiered_backtest.py, data/cache.py, and
every strategy NEVER import a provider module directly and NEVER know
which provider supplied the data they're looking at. Switching
providers is a config value (data/provider_factory.py), not a code
change anywhere above this package.

Design note on future order flow (Trades/MBP-1/MBO): those schemas are
event-level records, not OHLCV bars, so they don't fit NativeSeries and
are deliberately NOT shoehorned into download_bars(). The extension
point is download_schema()/supports_schema() below -- unimplemented by
default, so adding a new provider or a new schema never requires
touching this base contract or the backtest engine, only adding a new
override where a provider actually supports it.
"""
from __future__ import annotations

from abc import ABC, abstractmethod
from dataclasses import dataclass
from datetime import datetime
from typing import Any, Optional

import pandas as pd

from quant_research.core.bar_data import NativeSeries
from quant_research.core.timeframe import Timeframe


@dataclass(frozen=True)
class ProviderSymbolInfo:
    """Minimal, provider-agnostic symbol/contract metadata used purely
    for cache versioning and download bookkeeping. This is deliberately
    LEANER than broker_model.SymbolSpec (tick size/value/volume
    limits/etc, needed by the fill model and lot sizing) -- SymbolSpec
    remains the broker-account-specific object the strategy/fill model
    use, unaffected by this refactor. `dataset_version` is a
    provider-defined cache-key string: MT5 uses a SymbolSpec content
    hash (invalidates the cache if the broker's contract terms drift);
    Databento uses dataset+schema+stype (invalidates the cache if you
    point the same symbol string at a different dataset/schema).
    """
    symbol: str
    provider: str
    dataset_version: str


@dataclass
class EarliestDateResult:
    requested_start: datetime
    earliest_found: Optional[datetime]   # None if no data at all was found
    truncated: bool                       # True if earliest_found > requested_start
    probe_calls: int


@dataclass
class MaxHistoryResult:
    series: NativeSeries
    earliest_date: EarliestDateResult


class DataProvider(ABC):
    """One instance per (provider, credentials/connection). Downloads
    native, never-resampled OHLCV bars for a single timeframe over a
    date range -- the one contract every provider must honor so
    everything above this package stays provider-agnostic.
    """

    name: str   # e.g. "mt5", "databento", "csv"

    @abstractmethod
    def symbol_info(self, symbol: str) -> ProviderSymbolInfo:
        """Provider-specific symbol/contract lookup, returning just
        enough to version the cache correctly."""

    @abstractmethod
    def download_bars(self, symbol: str, tf: Timeframe, date_from: datetime, date_to: datetime) -> NativeSeries:
        """Downloads native closed OHLCV bars over [date_from, date_to).
        Must never resample from a different timeframe -- every
        timeframe a strategy needs is fetched natively from the
        provider, matching what MT5's own iOpen/iClose(...,tf,...)
        (or the equivalent broker-side aggregation) would show."""

    def download_max_history(self, symbol: str, tf: Timeframe, requested_start: datetime,
                              date_to: Optional[datetime] = None) -> MaxHistoryResult:
        """Default: no special earliest-date probing -- just download
        the full requested range directly and report whether the
        result's first bar came back later than requested (truncated).
        Providers with platform-specific history caps (MT5's local
        terminal ~100k-bar ceiling) override this with real probing;
        providers whose API already reports/clips cleanly (Databento)
        can rely on this default.
        """
        date_to = date_to or datetime.now()
        series = self.download_bars(symbol, tf, requested_start, date_to)
        if len(series) == 0:
            return MaxHistoryResult(
                series=series,
                earliest_date=EarliestDateResult(requested_start, None, True, 1),
            )
        earliest = pd.Timestamp(series.time[0]).to_pydatetime()
        truncated = earliest > requested_start + pd.Timedelta(days=1)
        return MaxHistoryResult(
            series=series,
            earliest_date=EarliestDateResult(requested_start, earliest, truncated, 1),
        )

    def supports_schema(self, schema: str) -> bool:
        """Extension point for future non-OHLCV schemas (trades,
        mbp-1, mbo, ...). False by default -- override per provider
        as those schemas are actually implemented."""
        return schema.lower() in ("ohlcv-1m", "ohlcv_1m", "ohlcv1m")

    def download_schema(self, symbol: str, schema: str, date_from: datetime, date_to: datetime) -> Any:
        """Extension point for future non-OHLCV schemas. Deliberately
        NOT wired into the backtest engine (event-level records don't
        fit NativeSeries) -- raises until a provider overrides it for a
        schema it actually supports beyond OHLCV bars."""
        raise NotImplementedError(
            f"{self.name} does not support schema={schema!r} yet. "
            f"OHLCV timeframes should use download_bars()/download_max_history() instead."
        )

    def close(self) -> None:
        """Optional: release any connection/session. Default no-op."""
