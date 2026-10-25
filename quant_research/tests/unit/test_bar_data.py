"""Layer 1 parity: bar_data.py's cursor + partial-bar aggregator --
flagged by the architecture review as the highest-risk component,
since it reconstructs the EA's GetLiveVWAP() shift-0 "forming bar" read
from the M1 clock stream. Uses a small, fully hand-traceable dataset.
"""
import numpy as np

from quant_research.core.bar_data import MultiTimeframeData, NativeSeries
from quant_research.core.timeframe import Timeframe


def _times(start: str, count: int, step_minutes: int) -> np.ndarray:
    base = np.datetime64(start, "s")
    return base + np.arange(count) * np.timedelta64(step_minutes, "m")


def _build_m1(start: str, n_minutes: int, price0: float = 20000.0) -> NativeSeries:
    t = _times(start, n_minutes, 1)
    closes = price0 + np.arange(n_minutes)          # 20000, 20001, 20002, ...
    opens = closes - 1
    highs = closes + 0.5
    lows = closes - 1.5
    vol = np.full(n_minutes, 10.0)
    return NativeSeries(Timeframe.M1, t, opens, highs, lows, closes, vol, np.zeros(n_minutes))


def _build_m15_from_m1(m1: NativeSeries) -> NativeSeries:
    # Native M15 bars aggregated by an INDEPENDENT loop (not bar_data.py's
    # aggregator) -- this is the reference against which the aggregator's
    # live (shift-0) reconstruction is checked.
    n_bars = len(m1.time) // 15
    times, opens, highs, lows, closes, vols = [], [], [], [], [], []
    for b in range(n_bars):
        sl = slice(b * 15, b * 15 + 15)
        times.append(m1.time[sl][0])
        opens.append(m1.open[sl][0])
        highs.append(m1.high[sl].max())
        lows.append(m1.low[sl].min())
        closes.append(m1.close[sl][-1])
        vols.append(m1.volume[sl].sum())
    return NativeSeries(Timeframe.M15, np.array(times), np.array(opens), np.array(highs),
                         np.array(lows), np.array(closes), np.array(vols), np.zeros(n_bars))


def test_cursor_forming_bar_matches_partial_native_aggregation():
    m1 = _build_m1("2026-06-15T16:30:00", 45)   # exactly 3 full M15 bars
    m15_full = _build_m15_from_m1(m1)
    data = MultiTimeframeData(m1, {Timeframe.M15: NativeSeries(Timeframe.M15, m15_full.time[:0],
                                                                m15_full.open[:0], m15_full.high[:0],
                                                                m15_full.low[:0], m15_full.close[:0],
                                                                m15_full.volume[:0], m15_full.spread[:0])})
    # No closed M15 bars provided to the engine (simulating "not downloaded yet" /
    # still forming) -- step through only the FIRST 10 minutes of the first M15
    # bar and check the live (shift 0) aggregation against an independent
    # partial-slice computation over the same first 10 M1 bars.
    for i in range(10):
        data.step(i)

    expected_high = m1.high[:10].max()
    expected_low = m1.low[:10].min()
    expected_close = m1.close[9]
    expected_open = m1.open[0]
    expected_vol = m1.volume[:10].sum()

    assert data.high(Timeframe.M15, 0) == expected_high
    assert data.low(Timeframe.M15, 0) == expected_low
    assert data.close(Timeframe.M15, 0) == expected_close
    assert data.open(Timeframe.M15, 0) == expected_open
    assert data.volume(Timeframe.M15, 0) == expected_vol


def test_cursor_closes_bar_and_shifts_correctly_at_boundary():
    m1 = _build_m1("2026-06-15T16:30:00", 45)
    m15_native = _build_m15_from_m1(m1)
    data = MultiTimeframeData(m1, {Timeframe.M15: m15_native})

    # Step through the first 15 minutes (bar 0 fully) plus 1 more minute
    # (bar 1 starts forming) -- at that point bar 0 must read as CLOSED
    # (shift 1), matching the EA's own new-bar detection semantics.
    new_bar_flags = []
    for i in range(16):
        _, _, closed = data.step(i)
        new_bar_flags.append(closed[Timeframe.M15])

    # i=0 is a cold-start artifact (the cursor moves from its initial
    # "before any bar" state to bar 0 -- run_backtest's warm-start
    # sequencing consumes this step for initialize() and never exposes
    # it as a strategy-visible bar-close event; see backtest_engine.py).
    assert new_bar_flags[0] is True
    # The real boundary crossing (bar 0 closes, bar 1 starts forming) is at i=15.
    assert new_bar_flags[15] is True
    assert all(f is False for f in new_bar_flags[1:15])

    assert data.close(Timeframe.M15, 1) == m15_native.close[0]
    assert data.open(Timeframe.M15, 1) == m15_native.open[0]
    assert data.high(Timeframe.M15, 1) == m15_native.high[0]
    assert data.low(Timeframe.M15, 1) == m15_native.low[0]
    # Bar 1 (index 1) has just started forming, containing only 1 M1 bar so far.
    assert data.close(Timeframe.M15, 0) == m1.close[15]
    assert data.open(Timeframe.M15, 0) == m1.open[15]


def test_bars_since_returns_only_closed_bars_from_session_open_onward():
    m1 = _build_m1("2026-06-15T16:30:00", 60)   # 4 full M15 bars
    m15_native = _build_m15_from_m1(m1)
    data = MultiTimeframeData(m1, {Timeframe.M15: m15_native})

    for i in range(60):
        data.step(i)
    # forming_idx should now be 3 (4th bar, index 3, is forming); bars 0..2 are closed.

    session_open = m15_native.time[1]   # start from the SECOND bar onward
    bars = data.bars_since(Timeframe.M15, session_open)
    assert list(bars["time"]) == list(m15_native.time[1:3])   # bars 1 and 2 (bar 3 still forming, excluded)


def test_bars_since_empty_before_any_bar_closes():
    m1 = _build_m1("2026-06-15T16:30:00", 5)
    m15_native = _build_m15_from_m1(_build_m1("2026-06-15T16:30:00", 15))
    data = MultiTimeframeData(m1, {Timeframe.M15: m15_native})
    for i in range(5):
        data.step(i)
    bars = data.bars_since(Timeframe.M15, m1.time[0])
    assert len(bars["time"]) == 0


def test_reset_restores_higher_timeframe_cursor_for_reuse_across_runs():
    # Regression test: optimization/walk_forward.py's per-fold Optuna
    # objective (and cli/run_orb_is_oos.py) load ONE MultiTimeframeData
    # window and call run_backtest() on it once per trial -- reset()
    # is what makes that safe. Without it, a SECOND full pass over the
    # SAME instance finds every higher-timeframe cursor already parked
    # at the end from the FIRST pass, so advance_to() can never move
    # forward again and every M15 "just closed" flag reads False for
    # the entire second run.
    m1 = _build_m1("2026-06-15T16:30:00", 45)   # exactly 3 full M15 bars
    m15_native = _build_m15_from_m1(m1)
    data = MultiTimeframeData(m1, {Timeframe.M15: m15_native})

    def run_and_count_m15_closes() -> int:
        closes = 0
        for i in range(45):
            _sim_time, _is_new, closed_flags = data.step(i)
            if closed_flags[Timeframe.M15]:
                closes += 1
        return closes

    first_run_closes = run_and_count_m15_closes()
    assert first_run_closes == 3   # 3 M15 bars close within 45 M1 bars

    second_run_without_reset = run_and_count_m15_closes()
    assert second_run_without_reset == 0   # demonstrates the bug this test guards against

    data.reset()
    third_run_after_reset = run_and_count_m15_closes()
    assert third_run_after_reset == first_run_closes   # reset() makes reuse safe/idempotent
