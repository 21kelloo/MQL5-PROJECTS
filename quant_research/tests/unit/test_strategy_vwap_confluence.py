"""Layer 1 parity: the strategy's highest-risk ported logic --
RecomputeVWAPSeries/GetLiveVWAP, EvaluateConfluence (incl. the shift-5
same-day guard), and IsQualifyingM5Pullback -- checked against an
INDEPENDENT reference implementation written fresh in this test (not
copy-pasted from the strategy module), driven through the real
MultiTimeframeData/MarketContext plumbing so wiring bugs (off-by-one
shifts, session-boundary handling) are exercised too, not just the
arithmetic.
"""
import numpy as np
import pandas as pd

from quant_research.core.bar_data import MultiTimeframeData, NativeSeries
from quant_research.core.broker_model import SymbolSpec
from quant_research.core.strategy_base import Direction, MarketContext
from quant_research.core.timeframe import Timeframe
from quant_research.strategies.nas100_vwap_pullback import NAS100VWAPPullbackStrategy

NAS100 = SymbolSpec(symbol="NAS100", digits=2, point=0.01, tick_size=0.01, tick_value=1.0,
                     volume_step=0.01, volume_min=0.01, volume_max=100.0)

SESSION_START = "2026-06-15T16:30:00"   # a DST (summer) Monday


def _aggregate(m1: NativeSeries, tf_minutes: int, timeframe: Timeframe) -> NativeSeries:
    n_bars = len(m1.time) // tf_minutes
    times, opens, highs, lows, closes, vols = [], [], [], [], [], []
    for b in range(n_bars):
        sl = slice(b * tf_minutes, b * tf_minutes + tf_minutes)
        times.append(m1.time[sl][0]); opens.append(m1.open[sl][0])
        highs.append(m1.high[sl].max()); lows.append(m1.low[sl].min())
        closes.append(m1.close[sl][-1]); vols.append(m1.volume[sl].sum())
    return NativeSeries(timeframe, np.array(times), np.array(opens), np.array(highs),
                         np.array(lows), np.array(closes), np.array(vols), np.zeros(n_bars))


def _build_dataset(n_minutes: int, dip_bin_start: int | None = None, dip_depth: float = 2.0):
    """Monotonically increasing typical price (drives VWAP steadily up
    and keeps price well above it), with an optional dip spanning one
    full 5-minute M5 bin: the bin's LAST minute closes below its FIRST
    minute's open (so the aggregated M5 bar is red), then the uptrend
    resumes from the dipped level -- for pullback-qualification testing.
    """
    t = np.datetime64(SESSION_START, "s") + np.arange(n_minutes) * np.timedelta64(1, "m")
    base = 20000.0 + np.arange(n_minutes) * 1.0   # steady +1/minute drift
    opens = base.copy()
    closes = base.copy()

    if dip_bin_start is not None:
        bin_open_level = base[dip_bin_start]
        for k in range(5):
            level = bin_open_level - dip_depth * (k + 1) / 5.0   # linear decline across the bin
            opens[dip_bin_start + k] = level + 0.1
            closes[dip_bin_start + k] = level
        resume_level = closes[dip_bin_start + 4]
        for offset, k in enumerate(range(dip_bin_start + 5, n_minutes)):
            opens[k] = resume_level + offset + 1.0
            closes[k] = resume_level + offset + 1.0

    highs = np.maximum(opens, closes) + 0.1
    lows = np.minimum(opens, closes) - 0.1
    vol = np.full(n_minutes, 10.0)
    m1 = NativeSeries(Timeframe.M1, t, opens, highs, lows, closes, vol, np.zeros(n_minutes))
    m15 = _aggregate(m1, 15, Timeframe.M15)
    m5 = _aggregate(m1, 5, Timeframe.M5)
    return MultiTimeframeData(m1, {Timeframe.M15: m15, Timeframe.M5: m5})


def _reference_vwap(m15: NativeSeries, session_open: np.datetime64, up_to_closed_idx: int) -> tuple[float, float]:
    """Independent reference: cumulative sum(typical*vol)/sum(vol) over
    closed bars from session_open through up_to_closed_idx inclusive."""
    sum_pv, sum_v, last, prev = 0.0, 0.0, 0.0, 0.0
    for i in range(up_to_closed_idx + 1):
        if m15.time[i] < session_open:
            continue
        tp = (m15.high[i] + m15.low[i] + m15.close[i]) / 3.0
        sum_pv += tp * m15.volume[i]
        sum_v += m15.volume[i]
        prev = last
        last = sum_pv / sum_v if sum_v > 0 else 0.0
    return last, prev


def test_vwap_recompute_matches_independent_reference():
    data = _build_dataset(n_minutes=15 * 8)   # 8 full M15 bars
    strat = NAS100VWAPPullbackStrategy({"use_auto_dst": False, "market_open_time": "16:30",
                                         "no_trade_before_time": "16:30", "last_entry_time": "23:59",
                                         "force_close_time": "23:59"}, NAS100)
    ctx = MarketContext(data, NAS100)

    # Step to just after the 6th M15 bar closes (index 5 closed, bar 6 forming).
    stop_at = 15 * 6
    for i in range(stop_at + 1):
        sim_time, _, closed = data.step(i)
        ctx.now = pd.Timestamp(sim_time)
        ctx._closed_this_step = closed

    strat._recompute_vwap_series(ctx)
    session_open = np.datetime64(SESSION_START, "s")
    expected_cur, expected_prev = _reference_vwap(data.series[Timeframe.M15], session_open, up_to_closed_idx=5)

    assert abs(strat.vwap_cur_bar - expected_cur) < 1e-9
    assert abs(strat.vwap_prev_bar - expected_prev) < 1e-9


def test_confluence_requires_five_same_day_bars_shift5_guard():
    data = _build_dataset(n_minutes=15 * 8)
    strat = NAS100VWAPPullbackStrategy({"use_auto_dst": False, "market_open_time": "16:30",
                                         "no_trade_before_time": "16:30", "last_entry_time": "23:59",
                                         "force_close_time": "23:59",
                                         "trend_threshold_pct": 0.001}, NAS100)
    ctx = MarketContext(data, NAS100)

    # After only 3 closed M15 bars (shift 5 does not exist yet as a
    # same-day bar), confluence MUST be False regardless of how strong
    # the underlying price/VWAP conditions are.
    for i in range(15 * 3 + 1):
        sim_time, _, closed = data.step(i)
        ctx.now = pd.Timestamp(sim_time)
        ctx._closed_this_step = closed
    strat._recompute_vwap_series(ctx)
    assert not strat._evaluate_confluence(ctx, Direction.LONG)

    # After 6 closed M15 bars, shift 5 exists and is same-day -> with a
    # strong steady uptrend, LONG confluence must now be True.
    for i in range(15 * 3 + 1, 15 * 6 + 1):
        sim_time, _, closed = data.step(i)
        ctx.now = pd.Timestamp(sim_time)
        ctx._closed_this_step = closed
    strat._recompute_vwap_series(ctx)
    assert strat._evaluate_confluence(ctx, Direction.LONG)
    assert not strat._evaluate_confluence(ctx, Direction.SHORT)


def test_is_qualifying_m5_pullback_red_candle_above_live_vwap():
    dip_bin_start = 15 * 6   # the M5 bin starting exactly at the 7th M15 bar's open
    data = _build_dataset(n_minutes=15 * 7, dip_bin_start=dip_bin_start, dip_depth=2.0)
    strat = NAS100VWAPPullbackStrategy({"use_auto_dst": False, "market_open_time": "16:30",
                                         "no_trade_before_time": "16:30", "last_entry_time": "23:59",
                                         "force_close_time": "23:59",
                                         "trend_threshold_pct": 0.001}, NAS100)
    ctx = MarketContext(data, NAS100)

    m5_bar_close_idx = dip_bin_start + 5   # first M1 bar of the NEXT M5 bar -> the dip bin just closed
    for i in range(m5_bar_close_idx + 1):
        sim_time, _, closed = data.step(i)
        ctx.now = pd.Timestamp(sim_time)
        ctx._closed_this_step = closed
        if closed.get(Timeframe.M15):
            strat._recompute_vwap_series(ctx)

    o1 = ctx.open(Timeframe.M5, 1)
    c1 = ctx.close(Timeframe.M5, 1)
    assert c1 < o1, "the dip-containing M5 bar must be red for this test to be meaningful"
    live_vwap = strat._get_live_vwap(ctx)
    assert c1 > live_vwap, "the dip must stay above VWAP for this test to be meaningful"

    assert strat._is_qualifying_m5_pullback(ctx, Direction.LONG)
    # A red candle can never qualify a SHORT bias pullback (needs green).
    assert not strat._is_qualifying_m5_pullback(ctx, Direction.SHORT)
