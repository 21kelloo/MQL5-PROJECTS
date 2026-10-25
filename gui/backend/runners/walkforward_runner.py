"""Wraps the EXISTING walk-forward engine (optimization/walk_forward.py)
for the GUI. That engine's real job is per-fold Optuna re-optimization;
this runner ALSO supports the simpler "just replay these fixed
parameters across rolling windows" mode the GUI's Walk-Forward screen
defaults to, with NO new simulation code -- an empty `optimize_keys`
list makes suggest_params() return {} for every fold (see
optuna_search.suggest_params), so `fixed_params` (the user's chosen
parameter values) pass straight through unchanged and n_trials=1 means
each fold runs that exact configuration exactly once. Selecting one or
more optimize_keys switches the SAME call into genuine per-fold search,
still using nothing but the existing engine.
"""
from __future__ import annotations

from dataclasses import asdict
from typing import Any

import pandas as pd

from quant_research.core.backtest_engine import RunConfig
from quant_research.core.fills import SameBarTieBreak
from quant_research.core.timeframe import Timeframe
from quant_research.optimization.data_window import make_cache_window_loader
from quant_research.optimization.folds import WalkForwardConfig
from quant_research.optimization.objective import ObjectiveConfig
from quant_research.optimization.walk_forward import run_walk_forward

from gui.backend.registry import load_strategy_class
from gui.backend.runners.common import resolve_symbol_spec, stats_to_dict

GUI_MAGIC = 20260820


def run_walkforward_job(progress, job_id: str, req: dict[str, Any]) -> dict[str, Any]:
    progress[job_id] = {"status": "running", "stage": "generating folds", "progress_pct": 1.0}

    strategy_cls = load_strategy_class(req["strategy_key"])
    spec = resolve_symbol_spec(req["symbol"])
    window_loader = make_cache_window_loader(strategy_cls, req["symbol"], req["dataset_version"], Timeframe.M1)

    wf_config = WalkForwardConfig(
        mode=req.get("mode", "anchored"),
        initial_train=pd.DateOffset(days=req["initial_train_days"]),
        oos_period=pd.DateOffset(days=req["oos_days"]),
        step=pd.DateOffset(days=req["step_days"]),
        purge=pd.Timedelta(hours=req.get("purge_hours", 24.0)),
        embargo=pd.Timedelta(hours=req.get("embargo_hours", 24.0)),
        warmup=pd.Timedelta(days=req.get("warmup_days", 3.0)),
    )

    optimize_keys = req.get("optimize_keys") or []
    n_trials = req["n_trials"] if optimize_keys else 1   # no search requested -> replay the fixed params exactly once
    objective_config = ObjectiveConfig(starting_balance=req["starting_balance"])
    run_config_template = RunConfig(magic=GUI_MAGIC, starting_balance=req["starting_balance"], tie_break=SameBarTieBreak.PESSIMISTIC)

    # A cheap upfront estimate of fold count, purely for a sane progress
    # denominator -- generate_folds() itself is what's authoritative;
    # this only sizes the progress bar, never gates the actual run.
    from quant_research.optimization.folds import generate_folds
    try:
        n_folds_estimate = max(len(generate_folds(wf_config, req["date_from"], req["date_to"])), 1)
    except Exception:
        n_folds_estimate = 1

    def on_fold_complete(fr) -> None:
        pct = min(99.0, (fr.fold.index + 1) / n_folds_estimate * 100.0)
        progress[job_id] = {
            "status": "running", "stage": f"fold {fr.fold.index + 1}/{n_folds_estimate}",
            "progress_pct": round(pct, 1),
            "detail": f"OOS trades={fr.oos_stats.total_trades} netP=${fr.oos_stats.net_profit:,.0f}",
        }

    result = run_walk_forward(
        strategy_cls, spec, wf_config, optimize_keys, n_trials, objective_config, run_config_template,
        req["date_from"], req["date_to"], window_loader, fixed_params=req.get("params") or {},
        seed=req.get("seed", 42), on_fold_complete=on_fold_complete,
    )

    fold_rows = []
    for fr in result.folds:
        fold_rows.append({
            "window": fr.fold.index + 1,
            "is_start": str(fr.fold.train_start.date()), "is_end": str(fr.fold.train_end.date()),
            "oos_start": str(fr.fold.test_start.date()), "oos_end": str(fr.fold.test_end.date()),
            "is_return_pct": fr.train_stats.total_return_pct, "oos_return_pct": fr.oos_stats.total_return_pct,
            "is_profit_factor": fr.train_stats.profit_factor, "oos_profit_factor": fr.oos_stats.profit_factor,
            "is_max_dd_pct": fr.train_stats.max_drawdown_pct, "oos_max_dd_pct": fr.oos_stats.max_drawdown_pct,
            "oos_trades": fr.oos_stats.total_trades, "oos_win_rate": fr.oos_stats.win_rate,
            "champion_params": fr.champion_params, "robustness_score": fr.robustness_score,
        })

    oos_returns = [r["oos_return_pct"] for r in fold_rows]
    oos_pfs = [r["oos_profit_factor"] for r in fold_rows if r["oos_profit_factor"] not in (float("inf"), float("-inf"))]
    profitable = sum(1 for r in oos_returns if r > 0)
    summary = {
        "n_windows": len(fold_rows),
        "avg_oos_return_pct": round(sum(oos_returns) / len(oos_returns), 2) if oos_returns else 0.0,
        "median_oos_return_pct": round(float(pd.Series(oos_returns).median()), 2) if oos_returns else 0.0,
        "avg_oos_profit_factor": round(sum(oos_pfs) / len(oos_pfs), 2) if oos_pfs else 0.0,
        "worst_oos_drawdown_pct": round(min((r["oos_max_dd_pct"] for r in fold_rows), default=0.0), 2),
        "pct_profitable_windows": round(profitable / len(fold_rows) * 100.0, 1) if fold_rows else 0.0,
    }

    return {
        "request": req, "folds": fold_rows, "summary": summary,
        "aggregate_oos_stats": stats_to_dict(result.aggregate_oos_stats) if result.aggregate_oos_stats else None,
        "aggregate_robustness": result.aggregate_robustness,
        "total_trials": result.total_trials, "wall_clock_seconds": round(result.wall_clock_seconds, 1),
    }
