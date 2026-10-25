"""Captures a complete, reproducible experiment configuration: not just
the strategy's parameter values (export.py already covers that) but
everything else needed to re-run or audit an experiment later --
symbol/date range, the exact Tester settings it depends on, every
internal Python-only assumption with no EA-input equivalent, the
achieved results, and the environment it ran under.

Feeds into export.py's export_full() via `extra_manifest` so the .set/
JSON/CSV bundle and the full experiment record are always one artifact
set, never two things that can drift apart.
"""
from __future__ import annotations

import json
import platform
import sys
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

from quant_research.core.backtest_engine import RunConfig
from quant_research.core.broker_model import SymbolSpec

_TRACKED_PACKAGES = [
    "MetaTrader5", "pandas", "numpy", "pyarrow", "optuna",
    "scipy", "matplotlib", "pyyaml", "pytest", "lxml", "beautifulsoup4", "html5lib",
]

# Tester-side settings the Python engine's design depends on but that
# have no EA input -- these live in MT5 Tester's UI/properties, not in
# the .set file, so they must be set correctly by hand each time.
MT5_TESTER_SETTINGS = {
    "modelling_mode": "1 Minute OHLC (NOT Every Tick -- must match the engine's M1-clock design)",
    "spread_handling": "Leave at 'Current' / historical -- do NOT override to a fixed spread value",
    "commission_handling": "0 -- verify the Tester's commission template is zeroed to match SymbolSpec.commission_per_lot=0.0",
    "leverage": "Any reasonable value; Python models no margin/leverage logic at all",
    "execution_mode": "Default (irrelevant under OHLC modeling)",
}

# Every place the Python engine makes an assumption with no EA input
# behind it at all -- kept as a first-class, versioned list rather than
# only prose in chat, so it travels with every experiment record.
INTERNAL_ASSUMPTIONS = [
    {"assumption": "Simulation clock resolution",
     "detail": "M1-clocked, not true per-tick. Force-close/session-boundary checks resolve to the minute "
                "rather than the exact tick (accepted approximation vs. the EA's true OnTick)."},
    {"assumption": "Spread source",
     "detail": "Historical per-bar 'spread' field from MT5's own downloaded native bars, applied only at the "
                "instants the EA reads SYMBOL_ASK/SYMBOL_BID (entry, force-close). Falls back to "
                "RunConfig.default_spread_points only if that field is unavailable/zero."},
    {"assumption": "Same-bar SL/TP tie-break",
     "detail": "RunConfig.tie_break, default PESSIMISTIC (assumes SL hit first when one M1 bar's range "
                "contains both levels). Count of actual occurrences is tracked per run "
                "(BacktestResult.same_bar_conflicts) so this is a measured fact, not a guess, for each experiment."},
    {"assumption": "Gap-through fill",
     "detail": "If a bar's Open is already beyond SL/TP, fills at the worse-of {Open, level} for the trader."},
    {"assumption": "Commission", "detail": "SymbolSpec.commission_per_lot, default 0.0."},
    {"assumption": "Swap",
     "detail": "Always 0.0 in backtest_engine's fill logic. Legitimately correct for this strategy regardless "
                "(every position force-closes same trading day before any swap rollover), not a modeling gap."},
    {"assumption": "Margin/leverage", "detail": "Not modeled at all -- no margin calls, no rejected orders."},
    {"assumption": "InpSlippagePoints", "detail": "No equivalent in the fill model; MT5's own OHLC-mode "
                "tester generally doesn't reject fills on deviation either, so not expected to matter."},
]


def capture_environment() -> dict[str, Any]:
    import importlib.metadata as md
    versions = {}
    for pkg in _TRACKED_PACKAGES:
        try:
            versions[pkg] = md.version(pkg)
        except md.PackageNotFoundError:
            versions[pkg] = None
    return {"python_version": sys.version, "platform": platform.platform(), "packages": versions}


def capture_mt5_terminal_info(mt5_module=None) -> dict[str, Any]:
    try:
        if mt5_module is None:
            import MetaTrader5 as mt5_module
        ti = mt5_module.terminal_info()
        return {
            "api_version": mt5_module.version(),
            "terminal_build": ti.build if ti else None,
            "terminal_path": ti.path if ti else None,
            "data_path": ti.data_path if ti else None,
        }
    except Exception as e:
        return {"error": f"MT5 terminal info unavailable: {e}"}


def build_experiment_manifest(
    *,
    symbol: str,
    date_from: str,
    date_to: str,
    symbol_spec: SymbolSpec,
    run_config: RunConfig,
    reproduce_commands: list[str],
    results_stats_path: str | Path | None = None,
    mt5_module=None,
    notes: str = "",
) -> dict[str, Any]:
    """Assembles the full experiment record. Pass the result as
    `extra_manifest` to reporting.export.export_full() so it's bundled
    alongside the .set/JSON/CSV for the same run.
    """
    results = None
    if results_stats_path is not None:
        p = Path(results_stats_path)
        if p.exists():
            results = json.loads(p.read_text(encoding="utf-8"))

    return {
        "generated_at": datetime.now(timezone.utc).isoformat(),
        "notes": notes,
        "symbol": symbol,
        "date_range": {"from": date_from, "to": date_to},
        "symbol_spec": {
            "symbol": symbol_spec.symbol, "digits": symbol_spec.digits, "point": symbol_spec.point,
            "tick_size": symbol_spec.tick_size, "tick_value": symbol_spec.tick_value,
            "volume_step": symbol_spec.volume_step, "volume_min": symbol_spec.volume_min,
            "volume_max": symbol_spec.volume_max, "commission_per_lot": symbol_spec.commission_per_lot,
            "swap_long_per_lot": symbol_spec.swap_long_per_lot, "swap_short_per_lot": symbol_spec.swap_short_per_lot,
            "spec_version": symbol_spec.spec_version,
        },
        "run_config": {
            "magic": run_config.magic, "starting_balance": run_config.starting_balance,
            "tie_break": str(run_config.tie_break), "default_spread_points": run_config.default_spread_points,
        },
        "mt5_tester_settings_required": MT5_TESTER_SETTINGS,
        "internal_assumptions": INTERNAL_ASSUMPTIONS,
        "reproduce_commands": reproduce_commands,
        "results": results,
        "environment": capture_environment(),
        "mt5_terminal": capture_mt5_terminal_info(mt5_module),
    }
