"""Layer 1 parity: the DST session schedule against hand/independently
computed transition dates, ported EXACTLY from NthSundayOfMonth() /
GetUSDSTStartDate() / GetUSDSTEndDate() / IsUSDaylightSavingTime() /
GetActiveSessionSchedule() in the .mq5 source (naive broker-clock
comparison, not a real timezone library -- see module docstring in
nas100_vwap_pullback.py for why that approximation is intentional).
"""
import calendar
import datetime as dt

import pandas as pd
import pytest

from quant_research.strategies.nas100_vwap_pullback import (
    NAS100VWAPPullbackStrategy, _is_us_dst, _nth_sunday_of_month,
    _us_dst_end, _us_dst_start,
)
from quant_research.core.broker_model import SymbolSpec
from quant_research.core.strategy_base import MarketContext


def _independent_nth_sunday(year: int, month: int, nth: int) -> int:
    """Cross-check using Python's stdlib calendar module -- a
    deliberately DIFFERENT implementation path than
    _nth_sunday_of_month, so this isn't a tautological test."""
    cal = calendar.Calendar()
    sundays = [d for d in cal.itermonthdates(year, month)
               if d.month == month and d.weekday() == 6]  # Python weekday(): Sunday=6
    return sundays[nth - 1].day


@pytest.mark.parametrize("year", [2024, 2025, 2026, 2027, 2028])
def test_nth_sunday_of_month_matches_stdlib_calendar(year):
    assert _nth_sunday_of_month(year, 3, 2) == _independent_nth_sunday(year, 3, 2)
    assert _nth_sunday_of_month(year, 11, 1) == _independent_nth_sunday(year, 11, 1)


def test_dst_transition_dates_known_years():
    # US DST 2026: starts Sun 2026-03-08, ends Sun 2026-11-01 (independently verifiable federal rule).
    assert _us_dst_start(2026) == pd.Timestamp(2026, 3, 8, 2, 0)
    assert _us_dst_end(2026) == pd.Timestamp(2026, 11, 1, 2, 0)
    # US DST 2025: starts Sun 2025-03-09, ends Sun 2025-11-02.
    assert _us_dst_start(2025) == pd.Timestamp(2025, 3, 9, 2, 0)
    assert _us_dst_end(2025) == pd.Timestamp(2025, 11, 2, 2, 0)


def test_is_us_dst_boundary_behavior():
    # Just before start -> not DST; exactly at/after start -> DST.
    assert _is_us_dst(pd.Timestamp(2026, 3, 8, 1, 59)) is False
    assert _is_us_dst(pd.Timestamp(2026, 3, 8, 2, 0)) is True
    assert _is_us_dst(pd.Timestamp(2026, 6, 15, 12, 0)) is True
    # Just before end -> DST; exactly at/after end -> not DST.
    assert _is_us_dst(pd.Timestamp(2026, 11, 1, 1, 59)) is True
    assert _is_us_dst(pd.Timestamp(2026, 11, 1, 2, 0)) is False
    assert _is_us_dst(pd.Timestamp(2026, 1, 15, 12, 0)) is False


NAS100 = SymbolSpec(symbol="NAS100", digits=2, point=0.01, tick_size=0.01, tick_value=1.0,
                     volume_step=0.01, volume_min=0.01, volume_max=100.0)


def test_active_session_schedule_switches_summer_winter():
    strat = NAS100VWAPPullbackStrategy({}, NAS100)
    ctx = MarketContext.__new__(MarketContext)  # only .now is read by this method

    ctx.now = pd.Timestamp(2026, 6, 15, 12, 0)  # summer
    summer = strat._get_active_session_schedule(ctx)
    assert summer["market_open_min"] == 16 * 60 + 30
    assert summer["force_close_min"] == 22 * 60 + 55

    ctx.now = pd.Timestamp(2026, 1, 15, 12, 0)  # winter
    winter = strat._get_active_session_schedule(ctx)
    assert winter["market_open_min"] == 15 * 60 + 30
    assert winter["force_close_min"] == 21 * 60 + 55


def test_active_session_schedule_manual_mode_ignores_dst():
    strat = NAS100VWAPPullbackStrategy({"use_auto_dst": False}, NAS100)
    ctx = MarketContext.__new__(MarketContext)
    ctx.now = pd.Timestamp(2026, 1, 15, 12, 0)  # winter date, but manual mode -> summer-labelled defaults apply
    schedule = strat._get_active_session_schedule(ctx)
    assert schedule["market_open_min"] == 16 * 60 + 30
    assert schedule["force_close_min"] == 22 * 60 + 55
