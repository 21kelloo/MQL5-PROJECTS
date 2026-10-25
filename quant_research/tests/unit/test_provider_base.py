"""DataProvider ABC contract + default download_max_history behavior."""
from datetime import datetime, timedelta

import numpy as np
import pytest

from quant_research.core.bar_data import NativeSeries
from quant_research.core.timeframe import Timeframe
from quant_research.data.providers.base import DataProvider, ProviderSymbolInfo


def test_data_provider_cannot_be_instantiated_directly():
    with pytest.raises(TypeError):
        DataProvider()


class _StubProvider(DataProvider):
    """Minimal concrete provider for exercising the base class's
    default download_max_history() -- returns a fixed series
    regardless of the requested range, so truncation is controllable."""
    name = "stub"

    def __init__(self, first_bar_time: datetime, n_bars: int = 5):
        self.first_bar_time = first_bar_time
        self.n_bars = n_bars

    def symbol_info(self, symbol: str) -> ProviderSymbolInfo:
        return ProviderSymbolInfo(symbol=symbol, provider=self.name, dataset_version="v1")

    def download_bars(self, symbol, tf, date_from, date_to) -> NativeSeries:
        t = np.datetime64(self.first_bar_time, "s") + np.arange(self.n_bars) * np.timedelta64(tf.minutes, "m")
        z = np.zeros(self.n_bars)
        return NativeSeries(tf, t, z, z, z, z, z, z)


def test_default_download_max_history_not_truncated_when_first_bar_matches_request():
    requested = datetime(2020, 1, 1)
    provider = _StubProvider(first_bar_time=requested)
    result = provider.download_max_history("X", Timeframe.M1, requested, datetime(2020, 1, 2))
    assert result.earliest_date.truncated is False
    assert result.earliest_date.earliest_found == requested


def test_default_download_max_history_flags_truncation():
    requested = datetime(2020, 1, 1)
    actual_first = datetime(2023, 6, 1)
    provider = _StubProvider(first_bar_time=actual_first)
    result = provider.download_max_history("X", Timeframe.M1, requested, datetime(2023, 6, 2))
    assert result.earliest_date.truncated is True
    assert result.earliest_date.earliest_found == actual_first


def test_supports_schema_default_is_ohlcv_1m_only():
    provider = _StubProvider(first_bar_time=datetime(2020, 1, 1))
    assert provider.supports_schema("ohlcv-1m") is True
    assert provider.supports_schema("trades") is False


def test_download_schema_default_raises_not_implemented():
    provider = _StubProvider(first_bar_time=datetime(2020, 1, 1))
    with pytest.raises(NotImplementedError):
        provider.download_schema("X", "trades", datetime(2020, 1, 1), datetime(2020, 1, 2))
