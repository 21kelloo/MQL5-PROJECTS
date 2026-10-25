"""Native bar storage + shift-indexed cursors + the partial/live-bar
aggregator that reconstructs a still-forming higher-timeframe bar's
OHLCV from the base clock stream.

This is the highest-risk correctness component in the port: the EA's
GetLiveVWAP() reads the *currently forming* M15 bar
(iHigh/iLow/iClose/iVolume(_Symbol, PERIOD_M15, 0)) from inside the M5
pullback check. A downloaded native M15 series only contains *closed*
bars, so the forming bar has no native row to read -- it must be
reconstructed by folding in clock-resolution bars since that M15 bar's
open time. Closed bars (shift >= 1) always come from the native
downloaded series untouched, so they are exact; only shift 0 is ever
approximated, by the clock's own resolution.

The clock timeframe is normally M1 (matching the EA's approximated
per-tick behavior as closely as practical -- see the framework's
overall design decision). It is CONFIGURABLE, not hardcoded, because
MT5's local terminal enforces a hard ~100,000-bar cap on how much
history it will serve per symbol+timeframe regardless of chunking
(confirmed empirically 2026-08-10: neither request chunking, session
cycling, nor a full terminal restart with an edited MaxBars setting
raised it). Since that cap is on bar COUNT, a coarser clock (e.g. M5)
covers proportionally more calendar history for the same 100k bars --
so a walk-forward run can use a finer clock for its most recent window
(where M1 is available) and a coarser clock further back (trading
force-close/session-boundary timing precision from 1 minute to 5, in
exchange for years of additional regime coverage instead of ~3.5
months). See cli/run_download.py's max-history report and
mt5_downloader.explain_truncation() for the full investigation.
"""
from __future__ import annotations

from dataclasses import dataclass, field
from datetime import datetime
from typing import Optional

import numpy as np

from quant_research.core.timeframe import Timeframe


@dataclass
class NativeSeries:
    """One timeframe's downloaded, native (never resampled), closed bars."""
    timeframe: Timeframe
    time: np.ndarray      # datetime64[s], bar OPEN time, ascending, no duplicates
    open: np.ndarray
    high: np.ndarray
    low: np.ndarray
    close: np.ndarray
    volume: np.ndarray    # tick_volume
    spread: np.ndarray    # points, from MT5's per-bar 'spread' field (0 if unavailable)

    def __len__(self) -> int:
        return len(self.time)


_RESAMPLE_RULE = {
    Timeframe.M1: "1min", Timeframe.M5: "5min", Timeframe.M15: "15min",
    Timeframe.M30: "30min", Timeframe.H1: "1h",
}


def resample_native_series(series: NativeSeries, target_tf: Timeframe) -> NativeSeries:
    """Standard OHLCV aggregation (open=first, high=max, low=min,
    close=last, volume=sum) from a finer NativeSeries to a coarser
    target_tf. This is NOT used for MT5 (which fetches every timeframe
    natively -- see the module docstring on why "always native" matters
    for EA parity); it exists for providers that only offer a subset of
    granularities natively (Databento: ohlcv-1s/1m/1h/1d only) so a
    strategy's other required timeframes can be derived locally from
    whatever finer series IS cached, at zero additional provider cost.
    """
    if len(series) == 0:
        empty = np.array([])
        return NativeSeries(target_tf, empty.astype("datetime64[s]"), empty, empty, empty, empty, empty, empty)

    import pandas as pd
    df = pd.DataFrame({
        "open": series.open, "high": series.high, "low": series.low,
        "close": series.close, "volume": series.volume,
    }, index=pd.DatetimeIndex(series.time))
    rule = _RESAMPLE_RULE[target_tf]
    agg = (df.resample(rule, label="left", closed="left")
             .agg({"open": "first", "high": "max", "low": "min", "close": "last", "volume": "sum"})
             .dropna(subset=["open"]))
    return NativeSeries(
        timeframe=target_tf,
        time=agg.index.to_numpy(dtype="datetime64[s]"),
        open=agg["open"].to_numpy(dtype=float),
        high=agg["high"].to_numpy(dtype=float),
        low=agg["low"].to_numpy(dtype=float),
        close=agg["close"].to_numpy(dtype=float),
        volume=agg["volume"].to_numpy(dtype=float),
        spread=np.zeros(len(agg)),
    )


def slice_native_series(series: NativeSeries, date_from: np.datetime64, date_to: np.datetime64) -> NativeSeries:
    """Returns the subset of `series` with bar open time in
    [date_from, date_to). Shared by tiered_backtest.py (clock-tier
    slicing) and optimization/folds.py's per-fold data windows -- one
    slicing primitive, not a copy per caller.
    """
    mask = (series.time >= date_from) & (series.time < date_to)
    return NativeSeries(series.timeframe, series.time[mask], series.open[mask], series.high[mask],
                         series.low[mask], series.close[mask], series.volume[mask], series.spread[mask])


@dataclass
class _FormingBar:
    open_time: Optional[np.datetime64] = None
    open: Optional[float] = None
    high: Optional[float] = None
    low: Optional[float] = None
    close: Optional[float] = None
    volume: float = 0.0

    def reset(self) -> None:
        self.open_time = None
        self.open = None
        self.high = None
        self.low = None
        self.close = None
        self.volume = 0.0

    def fold_clock_bar(self, t: np.datetime64, o: float, h: float, l: float, c: float, v: float) -> None:
        if self.open_time is None:
            self.open_time = t
            self.open = o
            self.high = h
            self.low = l
        else:
            self.high = max(self.high, h)
            self.low = min(self.low, l)
        self.close = c
        self.volume += v


class _TimeframeCursor:
    """Tracks, for one native timeframe, which bar is currently
    "forming" as the M1 clock advances, using timestamp membership
    (not clock arithmetic) so broker feed gaps/holidays never desync
    the cursor from the actual downloaded bar boundaries.
    """

    def __init__(self, series: NativeSeries):
        self.series = series
        self.forming_idx: int = -1   # index of the bar currently forming; -1 = before first bar
        self.forming = _FormingBar()

    def advance_to(self, sim_time: np.datetime64) -> bool:
        """Advance so that series.time[forming_idx] is the latest bar
        whose open time <= sim_time. Returns True if a new bar just
        started forming this call (i.e. the previous one just closed).
        """
        n = len(self.series.time)
        moved = False
        while self.forming_idx + 1 < n and self.series.time[self.forming_idx + 1] <= sim_time:
            self.forming_idx += 1
            moved = True
        if moved:
            self.forming.reset()
        return moved

    def closed_index(self, shift: int) -> Optional[int]:
        """shift=1 -> last CLOSED bar's index (the bar before the one
        currently forming); shift=2 -> one before that; etc.
        """
        idx = self.forming_idx - shift
        return idx if idx >= 0 else None

    def forming_open_time(self) -> Optional[np.datetime64]:
        if 0 <= self.forming_idx < len(self.series.time):
            return self.series.time[self.forming_idx]
        return None


class MultiTimeframeData:
    """Holds the base clock series plus every higher native timeframe a
    strategy requires, and drives their cursors/forming-bar aggregators
    in lockstep as the backtest steps forward one clock bar at a time.
    The clock is normally M1 but is configurable (see module docstring).
    """

    def __init__(self, clock: NativeSeries, higher: dict[Timeframe, NativeSeries]):
        for tf, s in higher.items():
            if s.timeframe != tf:
                raise ValueError(f"higher[{tf}] has series.timeframe={s.timeframe} -- key/series mismatch")
        self.clock_tf = clock.timeframe
        self.clock = clock
        self.series: dict[Timeframe, NativeSeries] = {clock.timeframe: clock, **higher}
        self.cursors: dict[Timeframe, _TimeframeCursor] = {
            tf: _TimeframeCursor(s) for tf, s in self.series.items()
        }

    def step_count(self) -> int:
        return len(self.clock.time)

    def reset(self) -> None:
        """Rewinds every cursor to its pre-simulation state (forming_idx
        back to -1, forming bar cleared) so this SAME instance can be fed
        into another, independent run_backtest() call. Without this,
        reusing one MultiTimeframeData across multiple runs (e.g. an
        Optuna objective that loads a train window once and backtests it
        once per trial, as optimization/walk_forward.py's _compute_fold
        and cli/run_orb_is_oos.py both do) silently breaks every run
        after the first for any HIGHER (non-clock) timeframe: advance_to
        only ever moves forming_idx forward, so a second run starting
        back at an early sim_time finds forming_idx already parked at
        the end of the series from the previous run and can never
        advance again -- every higher-timeframe "just closed" flag then
        reads False for the rest of that run. The clock's own cursor
        does not need this (step() unconditionally pins it to `i` every
        call), only the higher timeframes' cursors do.
        """
        for cursor in self.cursors.values():
            cursor.forming_idx = -1
            cursor.forming.reset()

    def step(self, i: int) -> tuple[np.datetime64, bool, dict[Timeframe, bool]]:
        """Advance to the i-th clock bar. Returns (sim_time,
        is_new_clock_bar, {tf: just_closed} for every timeframe,
        INCLUDING the clock's own timeframe if a strategy also uses it
        as a signal timeframe (e.g. an M5-clocked run where the
        strategy's Execution Engine also runs on M5) -- every step BY
        DEFINITION means the clock's previous bar just closed, so this
        is always True for the clock timeframe, matching the semantics
        every other timeframe already has.
        """
        sim_time = self.clock.time[i]

        closed_flags: dict[Timeframe, bool] = {self.clock_tf: True}
        for tf, cursor in self.cursors.items():
            if tf == self.clock_tf:
                continue
            closed_flags[tf] = cursor.advance_to(sim_time)
            # Fold this clock bar into the (possibly just-reset) forming aggregator.
            cursor.forming.fold_clock_bar(
                sim_time, self.clock.open[i], self.clock.high[i], self.clock.low[i],
                self.clock.close[i], self.clock.volume[i],
            )

        # The clock series' own cursor: shift 0 is simply row i itself
        # (no aggregation needed, it IS the base clock granularity).
        self.cursors[self.clock_tf].forming_idx = i
        return sim_time, True, closed_flags

    # ---- shift-indexed accessors used by MarketContext ----

    def open(self, tf: Timeframe, shift: int) -> Optional[float]:
        return self._field(tf, shift, "open")

    def high(self, tf: Timeframe, shift: int) -> Optional[float]:
        return self._field(tf, shift, "high")

    def low(self, tf: Timeframe, shift: int) -> Optional[float]:
        return self._field(tf, shift, "low")

    def close(self, tf: Timeframe, shift: int) -> Optional[float]:
        return self._field(tf, shift, "close")

    def volume(self, tf: Timeframe, shift: int) -> Optional[float]:
        return self._field(tf, shift, "volume")

    def bar_time(self, tf: Timeframe, shift: int):
        cursor = self.cursors[tf]
        if shift == 0:
            return cursor.forming.open_time
        idx = cursor.closed_index(shift)
        return cursor.series.time[idx] if idx is not None else None

    def bars_since(self, tf: Timeframe, since_time) -> dict[str, np.ndarray]:
        """All CLOSED bars with open time >= since_time, oldest->newest.
        Used for VWAP recompute-from-scratch-since-session-open, mirroring
        RecomputeVWAPSeries()'s own from-scratch loop rather than an
        incremental running sum.
        """
        cursor = self.cursors[tf]
        series = cursor.series
        last_closed = cursor.closed_index(1)
        if last_closed is None:
            empty = np.array([])
            return {"time": empty, "open": empty, "high": empty, "low": empty, "close": empty, "volume": empty}
        # series.time is ascending; find first index >= since_time within [0, last_closed]
        lo = int(np.searchsorted(series.time[: last_closed + 1], since_time, side="left"))
        sl = slice(lo, last_closed + 1)
        return {
            "time": series.time[sl], "open": series.open[sl], "high": series.high[sl],
            "low": series.low[sl], "close": series.close[sl], "volume": series.volume[sl],
        }

    def _field(self, tf: Timeframe, shift: int, name: str):
        cursor = self.cursors[tf]
        if shift == 0:
            return getattr(cursor.forming, name)
        idx = cursor.closed_index(shift)
        if idx is None:
            return None
        return getattr(cursor.series, name)[idx]
