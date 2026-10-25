"""DatabentoProvider: verifies auth-error handling, native 1m fetch +
UTC-naive conversion, and resampling to coarser timeframes -- all
against a MOCKED Historical client (no real API key/network needed).
The mock's shape (client.timeseries.get_range(...).to_df(...)) matches
the real databento==0.83.0 SDK, confirmed by direct inspection of the
installed package before writing this provider.
"""
from datetime import datetime

import numpy as np
import pandas as pd
import pytest

from quant_research.core.timeframe import Timeframe
from quant_research.data.providers.databento_provider import DatabentoAuthError, DatabentoProvider


def _minute_df(start: str, n: int, price0: float = 20000.0) -> pd.DataFrame:
    idx = pd.date_range(start, periods=n, freq="1min", tz="UTC")
    closes = price0 + np.arange(n) * 0.25
    return pd.DataFrame({
        "open": closes - 0.25, "high": closes + 0.5, "low": closes - 0.5,
        "close": closes, "volume": np.full(n, 100.0),
    }, index=idx)


class _FakeDBNStore:
    def __init__(self, df: pd.DataFrame):
        self._df = df

    def to_df(self, price_type="float", pretty_ts=True, tz="UTC", **kwargs):
        return self._df


class _FakeTimeseries:
    def __init__(self, df: pd.DataFrame):
        self._df = df
        self.calls = []

    def get_range(self, dataset, start, end, symbols, schema, stype_in):
        self.calls.append(dict(dataset=dataset, start=start, end=end, symbols=symbols,
                                schema=schema, stype_in=stype_in))
        return _FakeDBNStore(self._df)


class _FakeMetadata:
    def get_cost(self, **kwargs):
        return 1.23

    def get_dataset_range(self, dataset):
        return {"start": "2010-01-01", "end": "2026-08-11"}


class _FakeHistoricalClient:
    def __init__(self, df: pd.DataFrame):
        self.timeseries = _FakeTimeseries(df)
        self.metadata = _FakeMetadata()


def test_raises_auth_error_when_no_key_anywhere(monkeypatch):
    monkeypatch.delenv("DATABENTO_API_KEY", raising=False)
    with pytest.raises(DatabentoAuthError):
        DatabentoProvider(api_key=None)


def test_no_auth_error_when_client_injected_even_without_key(monkeypatch):
    monkeypatch.delenv("DATABENTO_API_KEY", raising=False)
    df = _minute_df("2024-01-01", 5)
    provider = DatabentoProvider(api_key=None, client=_FakeHistoricalClient(df))
    assert provider.name == "databento"


def test_download_bars_m1_native_strips_tz_to_naive():
    df = _minute_df("2024-01-01T00:00:00", 5)
    provider = DatabentoProvider(api_key="fake", client=_FakeHistoricalClient(df))
    series = provider.download_bars("NQ.c.0", Timeframe.M1, datetime(2024, 1, 1), datetime(2024, 1, 2))
    assert len(series) == 5
    assert series.time.dtype == np.dtype("datetime64[s]")
    assert series.time[0] == np.datetime64("2024-01-01T00:00:00")


def test_download_bars_uses_continuous_stype_and_native_schema():
    df = _minute_df("2024-01-01", 3)
    client = _FakeHistoricalClient(df)
    provider = DatabentoProvider(api_key="fake", dataset="GLBX.MDP3", stype_in="continuous", client=client)
    provider.download_bars("NQ.c.0", Timeframe.M1, datetime(2024, 1, 1), datetime(2024, 1, 2))
    assert len(client.timeseries.calls) == 1
    call = client.timeseries.calls[0]
    assert call["dataset"] == "GLBX.MDP3"
    assert call["schema"] == "ohlcv-1m"
    assert call["stype_in"] == "continuous"
    assert call["symbols"] == ["NQ.c.0"]


def test_download_bars_resamples_m1_to_m5_correctly():
    # 10 minutes of data -> exactly 2 M5 bars.
    df = _minute_df("2024-01-01T00:00:00", 10, price0=100.0)
    provider = DatabentoProvider(api_key="fake", client=_FakeHistoricalClient(df))
    series = provider.download_bars("NQ.c.0", Timeframe.M5, datetime(2024, 1, 1), datetime(2024, 1, 2))
    assert len(series) == 2
    assert series.timeframe == Timeframe.M5

    # Bar 0 aggregates M1 rows [0:5): open=first open, close=last close,
    # high=max high, low=min low, volume=sum.
    expected_open = df["open"].iloc[0]
    expected_close = df["close"].iloc[4]
    expected_high = df["high"].iloc[0:5].max()
    expected_low = df["low"].iloc[0:5].min()
    expected_volume = df["volume"].iloc[0:5].sum()
    assert series.open[0] == pytest.approx(expected_open)
    assert series.close[0] == pytest.approx(expected_close)
    assert series.high[0] == pytest.approx(expected_high)
    assert series.low[0] == pytest.approx(expected_low)
    assert series.volume[0] == pytest.approx(expected_volume)


def test_symbol_info_dataset_version_reflects_dataset_and_stype():
    df = _minute_df("2024-01-01", 1)
    p1 = DatabentoProvider(api_key="fake", dataset="GLBX.MDP3", stype_in="continuous", client=_FakeHistoricalClient(df))
    p2 = DatabentoProvider(api_key="fake", dataset="XNAS.ITCH", stype_in="raw_symbol", client=_FakeHistoricalClient(df))
    assert p1.symbol_info("NQ.c.0").dataset_version != p2.symbol_info("NQ.c.0").dataset_version


def test_estimate_cost_delegates_to_metadata_get_cost():
    df = _minute_df("2024-01-01", 1)
    provider = DatabentoProvider(api_key="fake", client=_FakeHistoricalClient(df))
    cost = provider.estimate_cost("NQ.c.0", Timeframe.M1, datetime(2010, 1, 1), datetime(2026, 1, 1))
    assert cost == 1.23


def test_empty_response_produces_empty_native_series():
    empty_df = pd.DataFrame(columns=["open", "high", "low", "close", "volume"])
    provider = DatabentoProvider(api_key="fake", client=_FakeHistoricalClient(empty_df))
    series = provider.download_bars("NQ.c.0", Timeframe.M1, datetime(2024, 1, 1), datetime(2024, 1, 2))
    assert len(series) == 0
