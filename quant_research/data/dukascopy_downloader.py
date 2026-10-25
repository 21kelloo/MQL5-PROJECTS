"""Dukascopy historical data source -- used to extend history beyond
MT5's local terminal rate-series cap (empirically confirmed 2026-08-10:
copy_rates_range()/copy_rates_from_pos() serve at most ~100,000 bars
per symbol+timeframe regardless of chunking, session cycling, or a
full terminal restart with an edited common.ini MaxBars value; see
mt5_downloader.py's find_earliest_available_date()/explain_truncation()
docstrings for the full investigation). Dukascopy provides free tick
data back to 1990 for many CFD/index instruments via their public
datafeed, with no such cap.

Uses the `duka` package's low-level fetch_day()/decompress() (URL
construction, LZMA decompression, DST-aware hour alignment -- the
fiddly, easy-to-get-wrong parts) but NOT its Candle/CSVDumper output,
which only keeps a single ask-price series and discards volume
entirely. Aggregation here instead keeps both sides and produces
NativeSeries-compatible bars: OHLC from BID (matching MT5's own
bid-based native bars), spread from the ask-bid difference (converted
to points via the target SymbolSpec, matching MT5's spread field
convention), and tick COUNT as the volume proxy (matching MT5's own
tick_volume semantic, which is a price-change count, not real traded
volume, for CFD/index instruments).

Documented assumption: Dukascopy is a DIFFERENT liquidity source than
whatever broker (e.g. Tickmill) the live EA/parity testing uses -- the
underlying index level tracks closely across venues, but tick-for-tick
prices, spread, and volume will NOT match exactly. This is only used
to extend WALK-FORWARD history depth for regime coverage; the recent,
broker-native window remains the one used for parity validation against
the live EA.
"""
from __future__ import annotations

from datetime import date, datetime, timedelta

import numpy as np
import pandas as pd

from quant_research.core.bar_data import NativeSeries
from quant_research.core.timeframe import Timeframe

_TF_PANDAS_RULE = {
    Timeframe.M1: "1min",
    Timeframe.M5: "5min",
    Timeframe.M15: "15min",
    Timeframe.M30: "30min",
    Timeframe.H1: "1h",
}

# Dukascopy's tick price encoding is a per-instrument fixed-point scale;
# 100000 (5 decimals) is correct for most FX pairs but must be verified
# per-instrument -- confirmed empirically for usatechidxusd, see
# verify_price_scale().
DEFAULT_PRICE_DIVISOR = 100_000.0


def fetch_day_ticks(symbol: str, day: date):
    """Returns raw normalized ticks for one calendar day: list of
    (datetime, ask, bid, ask_volume, bid_volume). Empty list on days
    with no data (weekends, no history yet, etc.)."""
    from duka.core import decompress, fetch_day
    raw = fetch_day(symbol, day)
    ticks = decompress(day, raw)
    return list(ticks) if ticks else []


def _weekdays(start: date, end: date):
    d = start
    one = timedelta(days=1)
    while d <= end:
        if d.weekday() != 5:   # Saturday: Dukascopy/FX markets never trade -- skip fetching entirely
            yield d
        d += one


def download_ticks_range(symbol: str, start: date, end: date, price_divisor: float = DEFAULT_PRICE_DIVISOR,
                          on_progress=None) -> pd.DataFrame:
    """Fetches every day in [start, end] and returns a single DataFrame
    indexed by tick time with columns ask/bid/ask_volume/bid_volume, in
    real price units (already divided by price_divisor)."""
    frames = []
    for i, day in enumerate(_weekdays(start, end)):
        ticks = fetch_day_ticks(symbol, day)
        if on_progress:
            on_progress(day, len(ticks))
        if not ticks:
            continue
        times, asks, bids, va, vb = zip(*ticks)
        frames.append(pd.DataFrame({
            "ask": np.asarray(asks, dtype=float),
            "bid": np.asarray(bids, dtype=float),
            "ask_volume": np.asarray(va, dtype=float),
            "bid_volume": np.asarray(vb, dtype=float),
        }, index=pd.to_datetime(times)))

    if not frames:
        return pd.DataFrame(columns=["ask", "bid", "ask_volume", "bid_volume"])

    df = pd.concat(frames).sort_index()
    return df


def aggregate_to_native_series(ticks_df: pd.DataFrame, tf: Timeframe, point_size: float) -> NativeSeries:
    """Aggregates a tick DataFrame (from download_ticks_range) into a
    NativeSeries for timeframe tf. OHLC from bid; volume = tick count;
    spread = mean(ask-bid) per bar, converted to points via point_size.
    """
    if ticks_df.empty:
        empty = np.array([])
        return NativeSeries(tf, empty.astype("datetime64[s]"), empty, empty, empty, empty, empty, empty)

    rule = _TF_PANDAS_RULE[tf]
    bid = ticks_df["bid"]
    ohlc = bid.resample(rule, label="left", closed="left").ohlc()
    count = bid.resample(rule, label="left", closed="left").count()
    spread_raw = (ticks_df["ask"] - ticks_df["bid"]).resample(rule, label="left", closed="left").mean()

    valid = count > 0
    ohlc = ohlc[valid]
    count = count[valid]
    spread_raw = spread_raw[valid]

    spread_points = (spread_raw / point_size).to_numpy() if point_size > 0 else np.zeros(len(spread_raw))

    return NativeSeries(
        timeframe=tf,
        time=ohlc.index.to_numpy(dtype="datetime64[s]"),
        open=ohlc["open"].to_numpy(dtype=float),
        high=ohlc["high"].to_numpy(dtype=float),
        low=ohlc["low"].to_numpy(dtype=float),
        close=ohlc["close"].to_numpy(dtype=float),
        volume=count.to_numpy(dtype=float),
        spread=spread_points,
    )


def download_max_history_dukascopy(symbol: str, timeframes: list[Timeframe], start: date, end: date,
                                    point_size: float, price_divisor: float = DEFAULT_PRICE_DIVISOR,
                                    on_progress=None) -> dict[Timeframe, NativeSeries]:
    """One tick download, aggregated natively into every requested
    timeframe (never resampled from an already-aggregated timeframe --
    all derived directly from the same raw ticks, consistent with the
    framework's "always native, never re-resampled" principle applied
    at the tick level instead of the MT5-native-bar level)."""
    ticks_df = download_ticks_range(symbol, start, end, price_divisor, on_progress)
    return {tf: aggregate_to_native_series(ticks_df, tf, point_size) for tf in timeframes}
