"""Minimal, incremental (O(1) per bar, no repainting) indicator state
used by strategies that need something beyond the EA-parity VWAP/session
primitives already in bar_data.py/session.py. Deliberately NOT a general
indicator library -- just the handful of well-defined, standard
calculations more than one strategy in this project needs, extracted
here specifically to avoid duplicating them (originally hand-rolled once
in strategies/vwap_holygrail.py, now shared).
"""
from __future__ import annotations

from typing import Optional

import pandas as pd


class WilderATR:
    """Average True Range, Wilder's smoothing (RMA) -- the standard,
    default "ATR" on virtually every trading platform. Feed bars in
    chronological order via update(); .value reflects the ATR through
    the most recently fed bar.
    """

    def __init__(self, period: int = 14):
        self.period = period
        self.value: Optional[float] = None
        self._prev_close: Optional[float] = None

    def update(self, high: float, low: float, close: float) -> Optional[float]:
        if self._prev_close is None:
            tr = high - low
        else:
            tr = max(high - low, abs(high - self._prev_close), abs(low - self._prev_close))
        self.value = tr if self.value is None else (self.value * (self.period - 1) + tr) / self.period
        self._prev_close = close
        return self.value


class EMA:
    """Exponential Moving Average, standard smoothing factor
    alpha = 2/(period+1). Seeds on the first observation (matches the
    common "first value = first sample" convention rather than waiting
    to accumulate a full simple-average seed window, so it starts
    producing values immediately with no warm-up gap)."""

    def __init__(self, period: int):
        self.period = period
        self._alpha = 2.0 / (period + 1.0)
        self.value: Optional[float] = None

    def update(self, sample: float) -> float:
        self.value = sample if self.value is None else self.value + self._alpha * (sample - self.value)
        return self.value


class SessionVWAP:
    """Session-anchored VWAP, recomputed FROM SCRATCH from every closed
    bar of a chosen timeframe since a session-open anchor time -- ports
    RecomputeVWAPSeries()/GetLiveVWAP()'s exact approach (originally
    hand-rolled once in strategies/nas100_vwap_pullback.py, now shared
    with strategies/overnight_drift.py). NOT an incrementally-updated
    running sum: recomputing from scratch each call means the anchor
    can differ per call (a strategy's own "session open" concept, e.g.
    the regular 09:30 session for VWAP Pullback vs. the overnight
    reopen time for Overnight Drift) with no drift/carry-over risk.
    """

    def __init__(self):
        self.sum_pv: float = 0.0
        self.sum_v: float = 0.0
        self.cur_bar: float = 0.0     # VWAP as of the last CLOSED bar
        self.prev_bar: float = 0.0    # VWAP as of the bar before that

    def recompute(self, ctx, timeframe, session_open) -> None:
        session_open_ts = pd.Timestamp(session_open)
        bars = ctx.bars_since(timeframe, session_open_ts.to_datetime64())
        sum_pv, sum_v = 0.0, 0.0
        last, prev = 0.0, 0.0
        n = len(bars["time"])
        for i in range(n):
            tp = (float(bars["high"][i]) + float(bars["low"][i]) + float(bars["close"][i])) / 3.0
            vol = float(bars["volume"][i])
            sum_pv += tp * vol
            sum_v += vol
            prev = last
            last = (sum_pv / sum_v) if sum_v > 0 else 0.0
        self.sum_pv = sum_pv
        self.sum_v = sum_v
        self.cur_bar = last
        self.prev_bar = prev if n > 1 else last

    def live(self, ctx, timeframe) -> float:
        """VWAP including the still-forming (shift 0) bar -- matches
        GetLiveVWAP()'s read of the currently-forming higher-timeframe bar.
        """
        h = ctx.high(timeframe, 0)
        l = ctx.low(timeframe, 0)
        c = ctx.close(timeframe, 0)
        v = ctx.volume(timeframe, 0)
        if h is None or l is None or c is None:
            return self.cur_bar
        tp = (h + l + c) / 3.0
        s_pv = self.sum_pv + tp * (v or 0.0)
        s_v = self.sum_v + (v or 0.0)
        return (s_pv / s_v) if s_v > 0 else self.cur_bar
