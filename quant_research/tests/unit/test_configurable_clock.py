"""Verifies MultiTimeframeData works with a non-M1 base clock (M5),
the capability added to extend usable walk-forward history depth
beyond MT5's ~100,000-bar-per-series local cache cap: M15 native data
goes back to 2022-05-16 (4.25 years) vs M1's 2026-04-29 (3.5 months),
so an M5-clocked backtest can use years more history at the cost of
session/force-close timing precision (1 min -> 5 min).
"""
import numpy as np

from quant_research.core.bar_data import MultiTimeframeData, NativeSeries
from quant_research.core.timeframe import Timeframe


def _times(start: str, count: int, step_minutes: int) -> np.ndarray:
    base = np.datetime64(start, "s")
    return base + np.arange(count) * np.timedelta64(step_minutes, "m")


def _build_m5(start: str, n_bars: int, price0: float = 20000.0) -> NativeSeries:
    t = _times(start, n_bars, 5)
    closes = price0 + np.arange(n_bars)
    opens = closes - 1
    highs = closes + 0.5
    lows = closes - 1.5
    vol = np.full(n_bars, 10.0)
    return NativeSeries(Timeframe.M5, t, opens, highs, lows, closes, vol, np.zeros(n_bars))


def _build_m15_from_m5(m5: NativeSeries) -> NativeSeries:
    n_bars = len(m5.time) // 3   # 3 M5 bars per M15 bar
    times, opens, highs, lows, closes, vols = [], [], [], [], [], []
    for b in range(n_bars):
        sl = slice(b * 3, b * 3 + 3)
        times.append(m5.time[sl][0]); opens.append(m5.open[sl][0])
        highs.append(m5.high[sl].max()); lows.append(m5.low[sl].min())
        closes.append(m5.close[sl][-1]); vols.append(m5.volume[sl].sum())
    return NativeSeries(Timeframe.M15, np.array(times), np.array(opens), np.array(highs),
                         np.array(lows), np.array(closes), np.array(vols), np.zeros(n_bars))


def test_m5_clock_constructs_and_reports_correct_timeframe():
    m5 = _build_m5("2022-06-01T16:30:00", 30)
    m15 = _build_m15_from_m5(m5)
    data = MultiTimeframeData(m5, {Timeframe.M15: m15})
    assert data.clock_tf == Timeframe.M5
    assert data.step_count() == 30


def test_m5_clock_cursor_and_forming_bar_behave_like_m1_clock_did():
    m5 = _build_m5("2022-06-01T16:30:00", 30)
    m15 = _build_m15_from_m5(m5)
    data = MultiTimeframeData(m5, {Timeframe.M15: m15})

    new_bar_flags = []
    for i in range(4):   # first M15 bar spans M5 indices 0,1,2; index 3 starts the next
        _, _, closed = data.step(i)
        new_bar_flags.append(closed[Timeframe.M15])

    assert new_bar_flags[0] is True   # cold-start artifact, same as the M1-clock case
    assert new_bar_flags[1] is False
    assert new_bar_flags[2] is False
    assert new_bar_flags[3] is True   # real boundary: M15 bar 0 closes, bar 1 starts forming

    assert data.close(Timeframe.M15, 1) == m15.close[0]
    # M15 bar 1 has only its first M5 bar folded in so far.
    assert data.open(Timeframe.M15, 0) == m5.open[3]
    assert data.close(Timeframe.M15, 0) == m5.close[3]


def test_clock_timeframe_itself_reports_just_closed_every_step():
    # Regression test: when the clock IS one of the strategy's own
    # signal timeframes (M5 here, matching NAS100VWAPPullbackStrategy's
    # Execution Engine), ctx.just_closed(clock_tf) must be True on
    # every step -- each step advancing the clock BY DEFINITION means
    # the clock's previous bar just closed. Missing this would silently
    # stop the M5 pullback check from ever firing in M5-clock mode.
    m5 = _build_m5("2022-06-01T16:30:00", 10)
    m15 = _build_m15_from_m5(_build_m5("2022-06-01T16:30:00", 30))
    data = MultiTimeframeData(m5, {Timeframe.M15: m15})
    for i in range(10):
        _, _, closed = data.step(i)
        assert closed[Timeframe.M5] is True


def test_m5_clock_bars_since_matches_m1_clock_semantics():
    m5 = _build_m5("2022-06-01T16:30:00", 45)
    m15 = _build_m15_from_m5(m5)
    data = MultiTimeframeData(m5, {Timeframe.M15: m15})
    for i in range(45):
        data.step(i)   # forming_idx ends at 14 (15th M15 bar forming); bars 0..13 closed

    session_open = m15.time[2]
    bars = data.bars_since(Timeframe.M15, session_open)
    assert list(bars["time"]) == list(m15.time[2:14])
