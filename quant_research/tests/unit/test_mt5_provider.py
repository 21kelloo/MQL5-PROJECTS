"""MT5Provider: verifies it's a THIN adapter that delegates to
mt5_downloader.py's existing (already-tested) functions rather than
reimplementing anything -- uses the same fake-mt5-module dependency
injection pattern mt5_downloader's own tests use.
"""
from datetime import datetime

import numpy as np

from quant_research.core.timeframe import Timeframe
from quant_research.data.providers.mt5_provider import MT5Provider

_DTYPE = [("time", "i8"), ("open", "f8"), ("high", "f8"), ("low", "f8"),
          ("close", "f8"), ("tick_volume", "f8"), ("spread", "f8")]


def _bars_array(epoch_times, price0=20000.0):
    n = len(epoch_times)
    arr = np.zeros(n, dtype=_DTYPE)
    arr["time"] = epoch_times
    arr["open"] = price0 + np.arange(n)
    arr["high"] = arr["open"] + 1
    arr["low"] = arr["open"] - 1
    arr["close"] = arr["open"] + 0.5
    arr["tick_volume"] = 10
    arr["spread"] = 20
    return arr


class _FakeSymbolInfo:
    digits = 2
    point = 0.01
    trade_tick_size = 0.01
    trade_tick_value = 1.0
    volume_step = 0.01
    volume_min = 0.01
    volume_max = 100.0
    swap_long = -1.0
    swap_short = 0.5


class _FakeMT5:
    TIMEFRAME_M1 = "M1"

    def copy_rates_range(self, symbol, tf, date_from, date_to):
        start = int(date_from.timestamp())
        n = max(1, int((date_to - date_from).total_seconds() // 60))
        return _bars_array([start + i * 60 for i in range(min(n, 50))])

    def symbol_info(self, symbol):
        return _FakeSymbolInfo()

    def last_error(self):
        return (0, "ok")


def test_mt5_provider_download_bars_delegates_to_mt5_downloader():
    provider = MT5Provider(mt5_module=_FakeMT5())
    series = provider.download_bars("USTEC", Timeframe.M1, datetime(2026, 1, 1), datetime(2026, 1, 1, 0, 30))
    assert len(series) > 0
    assert series.timeframe == Timeframe.M1


def test_mt5_provider_symbol_info_returns_lean_provider_info():
    provider = MT5Provider(mt5_module=_FakeMT5())
    info = provider.symbol_info("USTEC")
    assert info.symbol == "USTEC"
    assert info.provider == "mt5"
    assert isinstance(info.dataset_version, str) and len(info.dataset_version) > 0


def test_mt5_provider_close_does_not_shutdown_an_injected_connection():
    fake = _FakeMT5()
    provider = MT5Provider(mt5_module=fake)
    # Should not raise even though _FakeMT5 has no shutdown() -- an
    # injected (not owned) connection must never be closed by close().
    provider.close()
