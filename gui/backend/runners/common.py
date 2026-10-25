"""Shared helpers every runner (backtest/walk-forward/IS-OOS) needs:
resolving a SymbolSpec for whatever's actually cached, downsampling an
equity curve for the frontend chart, and turning engine dataclasses
into plain JSON. No simulation logic lives here -- that's 100% the
existing quant_research engine.
"""
from __future__ import annotations

from dataclasses import asdict
from typing import Any

import pandas as pd

from quant_research.config.symbols import FUTURES_SPECS, NAS100_FALLBACK_SPEC, futures_spec
from quant_research.core.backtest_engine import BacktestResult
from quant_research.core.broker_model import SymbolSpec
from quant_research.core.performance import PerformanceStats
from quant_research.core.timeframe import Timeframe
from quant_research.optimization.data_window import load_fold_window

# Loaded MultiTimeframeData cached per WORKER PROCESS (not per job): a
# multi-year M1 parquet read/slice is the single biggest fixed cost of
# any run, and ProcessPoolExecutor reuses the same worker across
# multiple submitted jobs of ANY kind (backtest, isoos), so the normal
# GUI workflow -- tweak a parameter, run again on the same symbol/date
# range -- skips the reload entirely from the second run onward.
# run_backtest() explicitly documents this data object as safe to
# reuse across repeated calls (it calls data.reset() itself).
_DATA_CACHE: dict[tuple, Any] = {}
_DATA_CACHE_MAX_ENTRIES = 3   # a full multi-timeframe window can be sizable; cap memory per worker process


def load_data_cached(strategy_cls, symbol: str, dataset_version: str, date_from: str, date_to: str):
    key = (strategy_cls, symbol, dataset_version, date_from, date_to)
    if key in _DATA_CACHE:
        return _DATA_CACHE[key]
    data = load_fold_window(strategy_cls, symbol, dataset_version, Timeframe.M1, date_from, date_to)
    if data is not None:
        if len(_DATA_CACHE) >= _DATA_CACHE_MAX_ENTRIES:
            _DATA_CACHE.pop(next(iter(_DATA_CACHE)))   # evict oldest
        _DATA_CACHE[key] = data
    return data


def resolve_symbol_spec(symbol: str) -> SymbolSpec:
    """Futures symbols (NQ.c.0, ES.c.0, ...) get their real published
    contract spec. Anything else (a cached MT5/CFD symbol like USTEC)
    falls back to NAS100_FALLBACK_SPEC's tick economics -- the same
    fallback this project's own strategies already use when no live
    MT5 terminal is connected (config/symbols.py's own documented
    default), so the GUI needs no live broker connection to backtest.
    """
    if symbol in FUTURES_SPECS:
        return futures_spec(symbol)
    return NAS100_FALLBACK_SPEC


def downsample_equity_curve(equity_curve: list, max_points: int = 2000) -> list[dict]:
    """A multi-year M1 backtest's raw equity curve can be millions of
    points -- far too many to ship to the browser or plot usefully.
    Resamples to at most `max_points` points (daily first, then a
    stride if even daily is still too many), matching this project's
    own established convention (cli/run_orb_equity_curves.py's
    identical daily-resample-for-plotting rationale)."""
    if not equity_curve:
        return []
    df = pd.DataFrame({"time": [e.time for e in equity_curve],
                        "equity": [e.equity for e in equity_curve],
                        "balance": [e.balance for e in equity_curve]})
    df["time"] = pd.to_datetime(df["time"])
    daily = df.set_index("time").resample("1D").last().dropna()
    if len(daily) > max_points:
        stride = max(1, len(daily) // max_points)
        daily = daily.iloc[::stride]
    return [{"t": t.strftime("%Y-%m-%d"), "equity": round(float(r.equity), 2), "balance": round(float(r.balance), 2)}
            for t, r in daily.iterrows()]


def stats_to_dict(stats: PerformanceStats) -> dict[str, Any]:
    return asdict(stats)


def deals_to_dicts(result: BacktestResult) -> list[dict[str, Any]]:
    rows = []
    for d in result.deals:
        rows.append({
            "open_time": str(d.open_time), "close_time": str(d.close_time),
            "direction": d.direction.value if hasattr(d.direction, "value") else str(d.direction),
            "volume": d.volume, "open_price": d.open_price, "close_price": d.close_price,
            "profit": d.profit, "swap": d.swap, "commission": d.commission,
            "net_profit": d.net_profit, "reason": d.reason,
            "r_multiple": None,   # no SL distance is retained on a closed Deal today -- left null rather than invented
            "duration_minutes": round((pd.Timestamp(d.close_time) - pd.Timestamp(d.open_time)).total_seconds() / 60.0, 1),
        })
    return rows


def monthly_yearly_breakdown(result: BacktestResult) -> dict[str, Any]:
    """Time-analysis section (section 13's "Monthly performance / Yearly
    performance / Best month / Worst month") -- computed purely from
    the existing Deal list (net_profit + close_time), no new engine
    metric invented."""
    if not result.deals:
        return {"monthly": [], "yearly": [], "best_month": None, "worst_month": None}
    df = pd.DataFrame({"close_time": pd.to_datetime([d.close_time for d in result.deals]),
                        "net_profit": [d.net_profit for d in result.deals]})
    monthly = df.set_index("close_time").resample("ME")["net_profit"].sum()
    yearly = df.set_index("close_time").resample("YE")["net_profit"].sum()
    monthly_rows = [{"period": t.strftime("%Y-%m"), "net_profit": round(float(v), 2)} for t, v in monthly.items()]
    yearly_rows = [{"period": t.strftime("%Y"), "net_profit": round(float(v), 2)} for t, v in yearly.items()]
    best = max(monthly_rows, key=lambda r: r["net_profit"]) if monthly_rows else None
    worst = min(monthly_rows, key=lambda r: r["net_profit"]) if monthly_rows else None
    return {"monthly": monthly_rows, "yearly": yearly_rows, "best_month": best, "worst_month": worst}
