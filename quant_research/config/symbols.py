"""Per-symbol broker specs. spec_version is a content hash of the
actual contract fields (tick_value/tick_size/volume_step/digits/...),
NOT a call-time timestamp -- it must stay stable across repeated calls
so a later run_backtest.py invocation's freshly-fetched live spec still
matches an earlier run_download.py's cache key. It only changes when
the broker's contract terms actually drift, which is the cache
invalidation data/cache.py is built around.
"""
from __future__ import annotations

import hashlib

from quant_research.core.broker_model import SymbolSpec

# Fallback used only if the live MT5 terminal is unavailable (e.g. unit
# tests, or sketching a run before connecting). Real runs should always
# prefer spec_from_mt5() below so the numbers match your actual broker.
NAS100_FALLBACK_SPEC = SymbolSpec(
    symbol="NAS100",
    digits=2,
    point=0.01,
    tick_size=0.01,
    tick_value=1.0,
    volume_step=0.01,
    volume_min=0.01,
    volume_max=100.0,
    commission_per_lot=0.0,
    swap_long_per_lot=0.0,
    swap_short_per_lot=0.0,
    spec_version="fallback",
)


# Well-known CME futures contract specs (module 3/12 of the
# multi-provider task): static, publicly-documented reference data
# (tick size/value per the exchange's own contract specifications),
# NOT queried live -- Databento's OHLCV-1m schema carries price/volume
# only, not contract economics, so this is the futures analogue of
# MT5's spec_from_mt5() for symbols that aren't MT5 CFDs at all.
# volume_step/min/max are whole contracts (futures don't fraction the
# way CFD lots do). Provided so the EXISTING backtest engine (fill
# model, lot sizing) can run structurally against Databento-sourced
# NQ/ES/GC/CL data for the multi-provider demonstration -- these are
# illustrative specs for proving data-pipeline compatibility, not a
# validated live-trading configuration (commission/swap intentionally
# left at 0.0; set real values before any live-money use).
FUTURES_SPECS: dict[str, SymbolSpec] = {
    "NQ.c.0": SymbolSpec(symbol="NQ.c.0", digits=2, point=0.25, tick_size=0.25, tick_value=5.00,
                          volume_step=1.0, volume_min=1.0, volume_max=100.0, spec_version="databento_NQ_static"),
    "ES.c.0": SymbolSpec(symbol="ES.c.0", digits=2, point=0.25, tick_size=0.25, tick_value=12.50,
                          volume_step=1.0, volume_min=1.0, volume_max=100.0, spec_version="databento_ES_static"),
    "GC.c.0": SymbolSpec(symbol="GC.c.0", digits=1, point=0.10, tick_size=0.10, tick_value=10.00,
                          volume_step=1.0, volume_min=1.0, volume_max=100.0, spec_version="databento_GC_static"),
    "CL.c.0": SymbolSpec(symbol="CL.c.0", digits=2, point=0.01, tick_size=0.01, tick_value=10.00,
                          volume_step=1.0, volume_min=1.0, volume_max=100.0, spec_version="databento_CL_static"),
    # Micro contracts (1/10th their full-size counterpart's tick value,
    # same tick size) -- added for the ORB project's smaller position-sizing
    # granularity, not used by the VWAP work.
    "MNQ.c.0": SymbolSpec(symbol="MNQ.c.0", digits=2, point=0.25, tick_size=0.25, tick_value=0.50,
                           volume_step=1.0, volume_min=1.0, volume_max=100.0, spec_version="databento_MNQ_static"),
    "MES.c.0": SymbolSpec(symbol="MES.c.0", digits=2, point=0.25, tick_size=0.25, tick_value=1.25,
                           volume_step=1.0, volume_min=1.0, volume_max=100.0, spec_version="databento_MES_static"),
}


def futures_spec(symbol: str) -> SymbolSpec:
    spec = FUTURES_SPECS.get(symbol)
    if spec is None:
        raise KeyError(f"No static futures spec for {symbol!r}. Known: {sorted(FUTURES_SPECS)}. "
                        f"Add an entry to FUTURES_SPECS if you need another contract.")
    return spec


def _content_hash(*fields) -> str:
    raw = "|".join(repr(f) for f in fields)
    return hashlib.sha1(raw.encode("utf-8")).hexdigest()[:16]


def spec_from_mt5(symbol: str, mt5_module=None) -> SymbolSpec:
    """Builds a SymbolSpec from the live MT5 terminal's symbol_info(),
    matching exactly what SymbolInfoDouble(...) would return to the EA
    running on the same account/symbol.
    """
    if mt5_module is None:
        import MetaTrader5 as mt5_module  # local import: only data/ code needs the MT5 package installed

    info = mt5_module.symbol_info(symbol)
    if info is None:
        raise RuntimeError(
            f"MetaTrader5.symbol_info('{symbol}') returned None -- is the terminal "
            f"connected and is '{symbol}' visible in Market Watch?"
        )

    digits, point = info.digits, info.point
    tick_size, tick_value = info.trade_tick_size, info.trade_tick_value
    volume_step, volume_min, volume_max = info.volume_step, info.volume_min, info.volume_max
    swap_long, swap_short = info.swap_long, info.swap_short

    version = _content_hash(symbol, digits, point, tick_size, tick_value,
                             volume_step, volume_min, volume_max, swap_long, swap_short)

    return SymbolSpec(
        symbol=symbol,
        digits=digits,
        point=point,
        tick_size=tick_size,
        tick_value=tick_value,
        volume_step=volume_step,
        volume_min=volume_min,
        volume_max=volume_max,
        commission_per_lot=0.0,   # MT5 symbol_info has no commission field; set explicitly per-account if needed
        swap_long_per_lot=swap_long,
        swap_short_per_lot=swap_short,
        spec_version=version,
    )
