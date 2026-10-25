"""core/performance.py: regression coverage for sortino_ratio's
zero-downside NaN bug (found while running Phase B's walk-forward
optimizer against real data -- a zero-trade window has an all-zero
daily-return series, so pandas' std() of the empty "downside" slice is
NaN, not 0, silently poisoning every weighted objective score built on
top of it).
"""
import pandas as pd
import pytest

from quant_research.core.performance import sortino_ratio


def test_sortino_zero_trades_flat_returns_is_zero_not_nan():
    flat = pd.Series([0.0, 0.0, 0.0, 0.0])
    result = sortino_ratio(flat)
    assert result == 0.0
    assert result == result  # not nan


def test_sortino_all_positive_returns_no_downside_is_zero_not_nan():
    all_up = pd.Series([0.01, 0.02, 0.015, 0.03])
    result = sortino_ratio(all_up)
    assert result == 0.0
    assert result == result  # not nan


def test_sortino_empty_series_is_zero():
    assert sortino_ratio(pd.Series([], dtype=float)) == 0.0


def test_sortino_with_real_downside_is_finite_and_nonzero():
    mixed = pd.Series([0.02, -0.01, 0.03, -0.02, 0.01])
    result = sortino_ratio(mixed)
    assert result == result  # not nan
    assert result != 0.0
