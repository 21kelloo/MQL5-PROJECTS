"""MT5Provider: a thin DataProvider adapter over the EXISTING
data/mt5_downloader.py module. No MT5 logic is reimplemented or
modified here -- this class only translates between the DataProvider
contract and the already-working, already-tested functions in
mt5_downloader.py (connect/download_bars/find_earliest_available_date/
download_max_history), including MT5's own history-cap probing.
"""
from __future__ import annotations

from datetime import datetime
from typing import Optional

from quant_research.core.bar_data import NativeSeries
from quant_research.core.timeframe import Timeframe
from quant_research.data import mt5_downloader
from quant_research.data.providers.base import (
    DataProvider, EarliestDateResult, MaxHistoryResult, ProviderSymbolInfo,
)


class MT5Provider(DataProvider):
    name = "mt5"

    def __init__(self, login: Optional[int] = None, password: Optional[str] = None,
                 server: Optional[str] = None, path: Optional[str] = None, mt5_module=None):
        self._owns_connection = mt5_module is None
        self._mt5 = mt5_module or mt5_downloader.connect(login=login, password=password, server=server, path=path)

    def symbol_info(self, symbol: str) -> ProviderSymbolInfo:
        from quant_research.config.symbols import spec_from_mt5
        spec = spec_from_mt5(symbol, self._mt5)
        return ProviderSymbolInfo(symbol=symbol, provider=self.name, dataset_version=spec.spec_version)

    def download_bars(self, symbol: str, tf: Timeframe, date_from: datetime, date_to: datetime) -> NativeSeries:
        return mt5_downloader.download_bars(symbol, tf, date_from, date_to, self._mt5)

    def download_max_history(self, symbol: str, tf: Timeframe, requested_start: datetime,
                              date_to: Optional[datetime] = None) -> MaxHistoryResult:
        # Delegates to mt5_downloader's real earliest-date binary-search
        # probing (the MT5-specific ~100k-bar local history cap
        # workaround) rather than the base class's naive default.
        result = mt5_downloader.download_max_history(symbol, tf, requested_start, date_to, self._mt5)
        return MaxHistoryResult(
            series=result.series,
            earliest_date=EarliestDateResult(
                requested_start=result.earliest_date.requested_start,
                earliest_found=result.earliest_date.earliest_found,
                truncated=result.earliest_date.truncated,
                probe_calls=result.earliest_date.probe_calls,
            ),
        )

    def close(self) -> None:
        if self._owns_connection:
            mt5_downloader.shutdown(self._mt5)
