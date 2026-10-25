"""CSVProvider: local-file provider, verified against a real temp CSV."""
from datetime import datetime

import pytest

from quant_research.core.timeframe import Timeframe
from quant_research.data.providers.csv_provider import CSVProvider


@pytest.fixture
def csv_root(tmp_path):
    d = tmp_path / "NQ.c.0"
    d.mkdir()
    (d / "M1.csv").write_text(
        "time,open,high,low,close,volume\n"
        "2024-01-01 00:00:00,100,101,99,100.5,10\n"
        "2024-01-01 00:01:00,100.5,102,100,101.5,12\n"
        "2024-01-01 00:02:00,101.5,103,101,102.5,15\n"
    )
    return tmp_path


def test_download_bars_reads_and_filters_by_range(csv_root):
    provider = CSVProvider(root=csv_root)
    series = provider.download_bars("NQ.c.0", Timeframe.M1, datetime(2024, 1, 1, 0, 1), datetime(2024, 1, 1, 0, 3))
    assert len(series) == 2   # rows at 00:01 and 00:02 only
    assert series.open[0] == 100.5


def test_download_bars_missing_file_raises_clear_error(csv_root):
    provider = CSVProvider(root=csv_root)
    with pytest.raises(FileNotFoundError):
        provider.download_bars("DOESNOTEXIST", Timeframe.M1, datetime(2024, 1, 1), datetime(2024, 1, 2))


def test_symbol_info_version_reflects_file(csv_root):
    provider = CSVProvider(root=csv_root)
    info = provider.symbol_info("NQ.c.0")
    assert info.provider == "csv"
    assert info.dataset_version.startswith("csv_")
