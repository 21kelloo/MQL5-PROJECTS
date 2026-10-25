"""strategies/overnight_drift.py: the VWAP-confirmed overnight-hold
strategy ported from OvernightDrift_EA.mq5 / "Overnight nas.mq5", with
the fixed-window entry replaced by a VWAP-confirmed one per explicit
instruction. Tests the properties unique to this port: the entry only
fires on an M15 close strictly above the session-anchored (overnight-
open-anchored) VWAP, never before the overnight window opens and never
more than once per session; the exit correctly handles a window that
WRAPS PAST MIDNIGHT (entry 17:05 ET, exit 03:00 ET the next day); and
the red-day filter gates entry exactly like the source EA's same-day
RTH open/close comparison.
"""
from __future__ import annotations

import numpy as np
import pytest

from quant_research.core.backtest_engine import RunConfig, run_backtest
from quant_research.core.bar_data import MultiTimeframeData, NativeSeries
from quant_research.core.broker_model import SymbolSpec
from quant_research.core.timeframe import Timeframe
from quant_research.strategies.overnight_drift import OvernightDriftStrategy, _in_window

SPEC = SymbolSpec(symbol="NQ.c.0", digits=2, point=0.25, tick_size=0.25, tick_value=5.00,
                   volume_step=1.0, volume_min=1.0, volume_max=100.0, spec_version="test")

# 2024-01-10 (Wed) is winter: NY = UTC-5 exactly, no DST ambiguity.
# entry 17:05 ET = 22:05 UTC same day; exit 03:00 ET = 08:00 UTC NEXT day.
DAY1 = "2024-01-10"
DAY2 = "2024-01-11"


def _m1_series(start_utc, n_minutes, price=100.0):
    times = np.datetime64(start_utc) + np.arange(n_minutes) * np.timedelta64(1, "m")
    o = np.full(n_minutes, price)
    h = np.full(n_minutes, price + 0.2)
    l = np.full(n_minutes, price - 0.2)
    c = np.full(n_minutes, price)
    return NativeSeries(Timeframe.M1, times, o, h, l, c, np.full(n_minutes, 10.0), np.zeros(n_minutes))


def _m1_series_with_dip(start_utc, n_minutes, override_from_utc, o, h, l, c, price=100.0):
    """Flat at `price` up to (not including) `override_from_utc`, then a
    fixed (open, high, low, close) block for every bar from there on --
    used to deterministically drive an M1 bar's range through a % SL/TP
    level without disturbing the (M15-only) VWAP entry condition."""
    series = _m1_series(start_utc, n_minutes, price=price)
    mask = series.time >= np.datetime64(override_from_utc)
    series.open[mask] = o
    series.high[mask] = h
    series.low[mask] = l
    series.close[mask] = c
    return series


def _m15_series(start_utc, rows, volume=100.0):
    """rows: list of (open, high, low, close) 15-min bars, back to back from start_utc."""
    n = len(rows)
    times = np.datetime64(start_utc) + np.arange(n) * np.timedelta64(15, "m")
    o = np.array([r[0] for r in rows], dtype=float)
    h = np.array([r[1] for r in rows], dtype=float)
    l = np.array([r[2] for r in rows], dtype=float)
    c = np.array([r[3] for r in rows], dtype=float)
    return NativeSeries(Timeframe.M15, times, o, h, l, c, np.full(n, volume), np.zeros(n))


def _run(m15_rows, params=None, m1_start=f"{DAY1}T21:30:00", m1_minutes=660, m15_start=f"{DAY1}T22:05:00"):
    """660 M1 minutes = 21:30 UTC day1 -> 08:30 UTC day2, comfortably spanning
    entry (22:05 UTC) through exit (08:00 UTC next day)."""
    m1 = _m1_series(m1_start, m1_minutes)
    m15 = _m15_series(m15_start, m15_rows)
    data = MultiTimeframeData(m1, {Timeframe.M15: m15})
    strategy = OvernightDriftStrategy(params or {}, SPEC)
    config = RunConfig(magic=1, starting_balance=100_000.0)
    result = run_backtest(strategy, data, SPEC, config)
    return strategy, result


# ---------------------------------------------------------------------
# _in_window: wrap-past-midnight window check
# ---------------------------------------------------------------------
def test_in_window_same_day_range():
    assert _in_window(600, 500, 700) is True
    assert _in_window(400, 500, 700) is False
    assert _in_window(700, 500, 700) is False   # half-open: b excluded


def test_in_window_wraps_midnight():
    entry, exit_ = 1025, 180   # 17:05 -> 03:00
    assert _in_window(1025, entry, exit_) is True     # exactly at entry
    assert _in_window(1439, entry, exit_) is True      # 23:59
    assert _in_window(0, entry, exit_) is True          # midnight
    assert _in_window(179, entry, exit_) is True         # 02:59
    assert _in_window(180, entry, exit_) is False         # exactly at exit -> excluded
    assert _in_window(600, entry, exit_) is False          # 10:00, outside


def test_in_window_equal_bounds_never_true():
    assert _in_window(500, 500, 500) is False


# ---------------------------------------------------------------------
# VWAP-confirmed entry: no entry until an M15 bar closes ABOVE the
# session-anchored VWAP; entry fires on the bar that does.
# ---------------------------------------------------------------------
def test_no_entry_while_m15_closes_at_or_below_vwap():
    # Every bar's own typical price equals its close (flat OHLC around
    # the close) -> VWAP tracks the close exactly -> never STRICTLY above.
    rows = [(100.0, 100.2, 99.8, 100.0)] * 6
    strategy, result = _run(rows)
    assert len(result.deals) == 0


def test_entry_fires_on_first_m15_close_strictly_above_vwap():
    rows = [
        (100.0, 100.2, 99.8, 100.0),   # TP=100 -> VWAP=100; close(100) not > 100 -> no entry yet
        (100.0, 102.0, 100.0, 102.0),  # TP=101.33; cumulative VWAP=(100+101.33)/2=100.67; close(102) > VWAP -> ENTRY
        (102.0, 102.2, 101.8, 102.0),
    ]
    strategy, result = _run(rows)
    assert len(result.deals) == 1
    assert result.deals[0].direction.value == "LONG"


def test_no_entry_before_overnight_window_opens():
    # M15 bars start well BEFORE the 22:05 UTC session open this time --
    # any close-above-VWAP before the window opens must NOT trigger entry.
    rows = [(100.0, 100.2, 99.8, 100.0), (100.0, 105.0, 100.0, 105.0)]
    strategy, result = _run(rows, m15_start=f"{DAY1}T20:00:00")
    # the confirming (2nd) bar closes at 20:15 UTC, well before entry_time (22:05) -> no trade
    assert len(result.deals) == 0


def test_only_one_entry_per_overnight_session():
    # Strong confirmation early, then ANOTHER strong up-close later the
    # same session -- must not open a second position (one per session).
    rows = [
        (100.0, 100.2, 99.8, 100.0),
        (100.0, 102.0, 100.0, 102.0),   # entry here
        (102.0, 110.0, 102.0, 110.0),   # would also "confirm" if re-checked -- must be ignored
        (110.0, 110.2, 109.8, 110.0),
    ]
    strategy, result = _run(rows)
    assert len(result.deals) == 1


# ---------------------------------------------------------------------
# Exit at the wrap-past-midnight boundary (London open, 03:00 ET = 08:00 UTC)
# ---------------------------------------------------------------------
def test_exit_closes_position_at_exit_time_next_day():
    rows = [
        (100.0, 100.2, 99.8, 100.0),
        (100.0, 102.0, 100.0, 102.0),   # entry confirmed here
        (102.0, 102.2, 101.8, 102.0),   # trailing bar so the cursor detects the entry bar's close
    ]
    strategy, result = _run(rows)
    assert len(result.deals) == 1
    deal = result.deals[0]
    # close_time must fall on DAY2 (crossed midnight) at/after 08:00 UTC
    close_ts = np.datetime64(deal.close_time)
    assert close_ts >= np.datetime64(f"{DAY2}T08:00:00")


# ---------------------------------------------------------------------
# Red-day filter -- mirrors the source EA's same-day RTH open/close compare
# ---------------------------------------------------------------------
def test_red_day_filter_blocks_entry_after_green_day():
    # RTH 09:30-16:00 ET = 14:30-21:00 UTC on DAY1. Rising M1 price through
    # RTH (green day) should leave prev_day_red False -> entry blocked when
    # the filter requires a RED day.
    m1 = _m1_series(f"{DAY1}T14:00:00", 19 * 60)  # 14:00 UTC day1 -> 09:00 UTC day2, spans RTH through past exit
    # Overwrite with a rising path through RTH so close > open (green day).
    n = len(m1.time)
    ramp = np.linspace(100.0, 110.0, n)
    m1 = NativeSeries(Timeframe.M1, m1.time, ramp, ramp + 0.1, ramp - 0.1, ramp,
                       np.full(n, 10.0), np.zeros(n))
    m15_rows = [(110.0, 110.2, 109.8, 110.0), (110.0, 120.0, 110.0, 120.0), (120.0, 120.2, 119.8, 120.0)]
    m15 = _m15_series(f"{DAY1}T22:05:00", m15_rows)
    data = MultiTimeframeData(m1, {Timeframe.M15: m15})
    strategy = OvernightDriftStrategy({"use_red_day_filter": True}, SPEC)
    config = RunConfig(magic=1, starting_balance=100_000.0)
    result = run_backtest(strategy, data, SPEC, config)
    assert strategy.prev_day_red is False
    assert len(result.deals) == 0


# ---------------------------------------------------------------------
# Percent-of-entry-price SL/TP (sl_tp_mode="PERCENT")
# ---------------------------------------------------------------------
# Same VWAP-confirming M15 pattern as test_entry_fires_on_first_m15_close_strictly_above_vwap:
# entry confirmed on the M15 bar closing at 22:20 UTC, at the flat M1 price of 100.0 ->
# entry_price=100.0 -> SL(1%)=99.0, TP(1.5%)=101.5 (both exact tick multiples, tick_size=0.25).
_ENTRY_ROWS = [
    (100.0, 100.2, 99.8, 100.0),
    (100.0, 102.0, 100.0, 102.0),   # entry confirmed here (M1 price still flat 100.0 at this instant)
    (102.0, 102.2, 101.8, 102.0),
]
_PCT_PARAMS = {"sl_tp_mode": "PERCENT", "stop_loss_pct": 1.0, "take_profit_pct": 1.5}


def test_percent_stop_loss_hit():
    m1 = _m1_series_with_dip(f"{DAY1}T21:30:00", 660, f"{DAY1}T22:21:00",
                              o=100.0, h=100.2, l=97.0, c=98.0)
    m15 = _m15_series(f"{DAY1}T22:05:00", _ENTRY_ROWS)
    data = MultiTimeframeData(m1, {Timeframe.M15: m15})
    strategy = OvernightDriftStrategy(_PCT_PARAMS, SPEC)
    config = RunConfig(magic=1, starting_balance=100_000.0)
    result = run_backtest(strategy, data, SPEC, config)
    assert len(result.deals) == 1
    deal = result.deals[0]
    assert deal.reason == "SL"
    assert deal.open_price == pytest.approx(100.0)
    assert deal.close_price == pytest.approx(99.0)   # 100.0 * (1 - 1%)


def test_percent_take_profit_hit():
    m1 = _m1_series_with_dip(f"{DAY1}T21:30:00", 660, f"{DAY1}T22:21:00",
                              o=100.0, h=103.0, l=99.8, c=102.0)
    m15 = _m15_series(f"{DAY1}T22:05:00", _ENTRY_ROWS)
    data = MultiTimeframeData(m1, {Timeframe.M15: m15})
    strategy = OvernightDriftStrategy(_PCT_PARAMS, SPEC)
    config = RunConfig(magic=1, starting_balance=100_000.0)
    result = run_backtest(strategy, data, SPEC, config)
    assert len(result.deals) == 1
    deal = result.deals[0]
    assert deal.reason == "TP"
    assert deal.open_price == pytest.approx(100.0)
    assert deal.close_price == pytest.approx(101.5)   # 100.0 * (1 + 1.5%)


def test_percent_sl_tp_neither_hit_closes_at_window_end():
    # Price never leaves [99.0, 101.5] after entry -> SL/TP never fire ->
    # must still close via the normal window-end (London open) force-close.
    strategy, result = _run(_ENTRY_ROWS, params=_PCT_PARAMS)
    assert len(result.deals) == 1
    deal = result.deals[0]
    assert deal.reason == "FORCE_CLOSE"


def test_red_day_filter_allows_entry_after_red_day():
    m1 = _m1_series(f"{DAY1}T14:00:00", 19 * 60)
    n = len(m1.time)
    ramp = np.linspace(110.0, 100.0, n)   # falling through RTH -> red day
    m1 = NativeSeries(Timeframe.M1, m1.time, ramp, ramp + 0.1, ramp - 0.1, ramp,
                       np.full(n, 10.0), np.zeros(n))
    m15_rows = [(100.0, 100.2, 99.8, 100.0), (100.0, 105.0, 100.0, 105.0), (105.0, 105.2, 104.8, 105.0)]
    m15 = _m15_series(f"{DAY1}T22:05:00", m15_rows)
    data = MultiTimeframeData(m1, {Timeframe.M15: m15})
    strategy = OvernightDriftStrategy({"use_red_day_filter": True}, SPEC)
    config = RunConfig(magic=1, starting_balance=100_000.0)
    result = run_backtest(strategy, data, SPEC, config)
    assert strategy.prev_day_red is True
    assert len(result.deals) == 1
