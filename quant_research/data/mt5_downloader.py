"""Historical data downloader (module 1). Thin, well-isolated wrapper
around the official `MetaTrader5` Python package -- this is the ONLY
file in the framework that imports it, so a future data source could
be swapped in without touching anything else.

Downloads native bars per timeframe directly (never resampled from a
finer timeframe), so a downloaded M15 bar is bit-for-bit what the EA's
own iOpen/iClose(...,PERIOD_M15,...) would see in MT5's own history.
"""
from __future__ import annotations

from dataclasses import dataclass
from datetime import datetime, timedelta

import numpy as np
import pandas as pd

from quant_research.core.bar_data import NativeSeries
from quant_research.core.timeframe import Timeframe

_MT5_TIMEFRAME_NAMES = {
    Timeframe.M1: "TIMEFRAME_M1",
    Timeframe.M5: "TIMEFRAME_M5",
    Timeframe.M15: "TIMEFRAME_M15",
    Timeframe.M30: "TIMEFRAME_M30",
    Timeframe.H1: "TIMEFRAME_H1",
}

# The terminal enforces a maxbars cap per single copy_rates_range() call
# (TerminalInfo.maxbars, commonly 100000). A multi-year M1 download can
# easily exceed that in one shot, which MT5 reports back as the
# unhelpful "(-2, 'Invalid params')" rather than a clear size error --
# so large ranges are always split into safely-sized chunks and
# concatenated, staying comfortably under the cap even accounting for
# near-24h CFD trading sessions. Sized to leave real headroom under the
# 100000-bar cap (e.g. M1: 60 days * ~1440 bars/day <= ~86400) while
# still keeping per-call payloads reasonable for a multi-year pull.
_CHUNK_DAYS = {
    Timeframe.M1: 60,
    Timeframe.M5: 300,
    Timeframe.M15: 800,
    Timeframe.M30: 1500,
    Timeframe.H1: 3000,
}


@dataclass
class EarliestDateResult:
    requested_start: datetime
    earliest_found: datetime | None   # None if no data at all was found
    truncated: bool                    # True if earliest_found > requested_start
    probe_calls: int


def _has_data_near(symbol: str, mt5_tf, probe_date: datetime, mt5_module, probe_days: int) -> bool:
    """A query for a range with no real history does not reliably
    return None/empty -- observed behavior is a single placeholder bar
    (the nearest real bar the terminal actually has) even for a request
    years outside any real coverage. len(rates) > 0 is therefore NOT
    sufficient evidence; require at least 2 distinct bar timestamps
    (which a single nearest-match placeholder can never produce) before
    concluding real data exists in the probed window.
    """
    rates = mt5_module.copy_rates_range(symbol, mt5_tf, probe_date, probe_date + timedelta(days=probe_days))
    if rates is None or len(rates) < 2:
        return False
    times = set(np.asarray(rates)["time"].tolist())
    return len(times) >= 2


def find_earliest_available_date(symbol: str, tf: Timeframe, requested_start: datetime,
                                  mt5_module=None, search_end: datetime | None = None,
                                  probe_days: int = 2) -> EarliestDateResult:
    """Binary-searches for the earliest date MT5 actually has bars for,
    starting no earlier than requested_start (per the "start from
    2020-01-01, fall back to whatever's actually available" policy --
    this never searches earlier than what was asked for, only later).

    Assumes availability is monotonic once it starts (true for broker
    history retention: if bars exist at date X they exist for every
    date after X up to now; day-to-day gaps like weekends/holidays are
    a separate, expected concern handled by data/cache.py's validator,
    not by this search).

    Precision note: each probe checks a probe_days-wide window
    STARTING at the probe date (not centered on it), so a probe can
    return "has data" from up to probe_days before the true boundary
    (the window's tail overlaps into the available region). The result
    is therefore accurate to within approximately +/- probe_days, never
    later than the truth -- i.e. it can only under-report how much
    history is missing, never over-report, which is the safe direction
    for the subsequent download (a too-early start just wastes a few
    empty chunk requests; it can never skip real data). probe_days=2
    balances that precision against false negatives from landing a
    single-day probe on a weekend/holiday hole.
    """
    if mt5_module is None:
        import MetaTrader5 as mt5_module
    mt5_tf = getattr(mt5_module, _MT5_TIMEFRAME_NAMES[tf])
    search_end = search_end or datetime.now()

    calls = 1
    if _has_data_near(symbol, mt5_tf, requested_start, mt5_module, probe_days):
        return EarliestDateResult(requested_start, requested_start, False, calls)

    lo, hi = requested_start, search_end
    calls += 1
    if not _has_data_near(symbol, mt5_tf, hi - timedelta(days=probe_days), mt5_module, probe_days):
        return EarliestDateResult(requested_start, None, True, calls)

    while (hi - lo) > timedelta(days=1):
        mid = lo + (hi - lo) / 2
        calls += 1
        if _has_data_near(symbol, mt5_tf, mid, mt5_module, probe_days):
            hi = mid
        else:
            lo = mid

    return EarliestDateResult(requested_start, hi, True, calls)


def connect(login: int | None = None, password: str | None = None,
            server: str | None = None, path: str | None = None):
    """Initializes (and optionally logs into) the MT5 terminal. Returns
    the `MetaTrader5` module itself so callers can pass it through
    explicitly (keeps every other function in this module test-friendly
    via dependency injection instead of a hidden global import).
    """
    import MetaTrader5 as mt5

    ok = mt5.initialize(path=path) if path else mt5.initialize()
    if not ok:
        raise RuntimeError(f"MetaTrader5.initialize() failed: {mt5.last_error()}")

    if login is not None:
        if not mt5.login(login, password=password, server=server):
            raise RuntimeError(f"MetaTrader5.login() failed: {mt5.last_error()}")

    return mt5


def shutdown(mt5_module=None) -> None:
    if mt5_module is None:
        import MetaTrader5 as mt5_module
    mt5_module.shutdown()


def download_bars(symbol: str, tf: Timeframe, date_from: datetime, date_to: datetime,
                   mt5_module=None, chunk_days: int | None = None) -> NativeSeries:
    """Downloads one timeframe's native closed bars over [date_from, date_to],
    transparently chunking large ranges (see _CHUNK_DAYS)."""
    if mt5_module is None:
        import MetaTrader5 as mt5_module

    mt5_tf = getattr(mt5_module, _MT5_TIMEFRAME_NAMES[tf])
    step = timedelta(days=chunk_days or _CHUNK_DAYS[tf])

    frames: list[pd.DataFrame] = []
    cur = date_from
    while cur < date_to:
        nxt = min(cur + step, date_to)
        rates = mt5_module.copy_rates_range(symbol, mt5_tf, cur, nxt)
        if rates is not None and len(rates) > 0:
            frames.append(pd.DataFrame(rates))
        cur = nxt

    if not frames:
        raise RuntimeError(
            f"No rates returned for {symbol} {tf.value} in range {date_from}..{date_to}: "
            f"{mt5_module.last_error()}"
        )

    df = (pd.concat(frames, ignore_index=True)
          .drop_duplicates(subset="time")
          .sort_values("time")
          .reset_index(drop=True))
    time = pd.to_datetime(df["time"], unit="s").to_numpy(dtype="datetime64[s]")

    return NativeSeries(
        timeframe=tf,
        time=time,
        open=df["open"].to_numpy(dtype=float),
        high=df["high"].to_numpy(dtype=float),
        low=df["low"].to_numpy(dtype=float),
        close=df["close"].to_numpy(dtype=float),
        volume=df["tick_volume"].to_numpy(dtype=float),
        spread=df["spread"].to_numpy(dtype=float) if "spread" in df.columns else np.zeros(len(df)),
    )


@dataclass
class MaxHistoryResult:
    series: NativeSeries
    earliest_date: EarliestDateResult


def download_max_history(symbol: str, tf: Timeframe, requested_start: datetime,
                          date_to: datetime | None = None, mt5_module=None,
                          chunk_days: int | None = None) -> MaxHistoryResult:
    """Finds the earliest available date (never earlier than
    requested_start; falls back to whatever's actually available if the
    broker can't go back that far) and downloads everything from there
    to date_to (default: now)."""
    if mt5_module is None:
        import MetaTrader5 as mt5_module
    date_to = date_to or datetime.now()

    earliest = find_earliest_available_date(symbol, tf, requested_start, mt5_module, search_end=date_to)
    if earliest.earliest_found is None:
        raise RuntimeError(
            f"No {tf.value} data available for {symbol} anywhere between {requested_start} and {date_to}: "
            f"{mt5_module.last_error()}"
        )

    series = download_bars(symbol, tf, earliest.earliest_found, date_to, mt5_module, chunk_days)
    return MaxHistoryResult(series=series, earliest_date=earliest)


def download_max_history_multi_timeframe(symbol: str, timeframes: list[Timeframe], requested_start: datetime,
                                          date_to: datetime | None = None,
                                          mt5_module=None) -> dict[Timeframe, MaxHistoryResult]:
    """Same policy as download_max_history, applied independently per
    timeframe -- M1/M5/M15 commonly have DIFFERENT broker retention
    limits (finer granularity is typically retained for less time), so
    each timeframe's earliest-available date is discovered separately
    rather than assuming they match."""
    if mt5_module is None:
        import MetaTrader5 as mt5_module
    date_to = date_to or datetime.now()
    wanted = {Timeframe.M1, *timeframes}
    return {tf: download_max_history(symbol, tf, requested_start, date_to, mt5_module) for tf in wanted}


def download_multi_timeframe(symbol: str, timeframes: list[Timeframe], date_from: datetime,
                              date_to: datetime, mt5_module=None) -> dict[Timeframe, NativeSeries]:
    """Downloads M1 (the engine's base clock) plus every timeframe a
    strategy declares in required_timeframes, all natively."""
    if mt5_module is None:
        import MetaTrader5 as mt5_module

    wanted = {Timeframe.M1, *timeframes}
    return {tf: download_bars(symbol, tf, date_from, date_to, mt5_module) for tf in wanted}


def explain_truncation(results: dict[Timeframe, "MaxHistoryResult"], requested_start: datetime,
                        mt5_module=None) -> str:
    """Diagnosis of WHY history is truncated relative to requested_start.

    Confirmed empirically (2026-08-10 investigation against a live
    Tickmill account): copy_rates_range() does NOT return None/empty for
    a request entirely outside real coverage -- it returns a single
    placeholder bar (now filtered out by _has_data_near's >=2-distinct-
    timestamps check). The actual binding constraint found was the
    LOCAL TERMINAL's own history cache depth: common.ini's
    `[Charts] MaxBars=100000` (surfaced via TerminalInfo.maxbars),
    which caps how many bars the terminal retains per symbol+timeframe
    regardless of how requests are chunked -- confirmed by every
    timeframe's total landing at essentially exactly that cap, and
    coarser timeframes covering proportionally more calendar time for
    the same bar count (a bar-count cap signature, not a broker
    calendar-date retention signature, which would instead show all
    timeframes truncated at roughly the SAME date).

    This is a LOCAL, user-adjustable setting (Tools -> Options -> Charts
    -> Max bars in history), not a broker or MT5-platform limit -- the
    broker's true retention beyond this cap is simply unobserved until
    it's raised.
    """
    truncated = {tf: r for tf, r in results.items() if r.earliest_date.truncated and r.earliest_date.earliest_found}
    if not truncated:
        return "No truncation observed -- full requested history was available for every timeframe."

    maxbars = None
    if mt5_module is not None:
        ti = mt5_module.terminal_info()
        maxbars = ti.maxbars if ti else None

    lines = []
    if maxbars is not None and any(len(r.series) >= int(maxbars * 0.999) for r in truncated.values()):
        lines.append(f"Cause: LOCAL terminal history cache cap (TerminalInfo.maxbars={maxbars}), "
                      f"not a broker or MT5-platform limit -- every truncated series lands at "
                      f"essentially exactly this many bars. Adjustable via Tools > Options > Charts "
                      f"> Max bars in history (or common.ini's [Charts] MaxBars=).")
    else:
        lines.append("Cause: undetermined from available evidence -- bar counts do not match "
                      "TerminalInfo.maxbars, so this may be a genuine broker retention limit. "
                      "Re-probe after ruling out the local cache cap.")

    lines.append("Per-timeframe result:")
    for tf in (Timeframe.M1, Timeframe.M5, Timeframe.M15):
        if tf in results:
            r = results[tf]
            lines.append(f"  {tf.value}: earliest={r.earliest_date.earliest_found}  bars={len(r.series)}"
                          f"  (requested {requested_start})")
    return "\n".join(lines)
