"""Wraps the EXISTING single-run engine (data_window.load_fold_window +
backtest_engine.run_backtest + performance.compute_stats) for the GUI.
No simulation logic here at all -- this module only translates a
BacktestRequest into those exact calls and translates the result back
to JSON, using the SAME on_checkpoint hook Optuna pruning already uses
(core/backtest_engine.py) for REAL (not fake) progress percentages.

Must stay a plain, module-level, picklable function: it runs inside a
ProcessPoolExecutor worker (jobs.py), and Windows' default "spawn"
start method re-imports this module fresh in the child process.

Loaded data is cached per worker process (see runners/common.py's
load_data_cached): the parquet read + slice in load_fold_window is the
single biggest fixed cost of any run on this project's multi-year M1
datasets (a NQ.c.0 M1 series is ~4.7M rows), and ProcessPoolExecutor
reuses the SAME worker process across multiple submitted jobs -- so
iterating on parameters for the same symbol/date-range (the normal GUI
workflow: tweak a setting, run again) skips that reload entirely from
the second run onward.
"""
from __future__ import annotations

from typing import Any

from quant_research.core.backtest_engine import RunConfig, run_backtest
from quant_research.core.fills import SameBarTieBreak
from quant_research.core.performance import compute_stats

from gui.backend.registry import load_strategy_class
from gui.backend.runners.common import (
    deals_to_dicts, downsample_equity_curve, load_data_cached, monthly_yearly_breakdown, resolve_symbol_spec,
    stats_to_dict,
)

GUI_MAGIC = 20260820


def run_backtest_job(progress, job_id: str, req: dict[str, Any]) -> dict[str, Any]:
    progress[job_id] = {"status": "running", "stage": "loading data", "progress_pct": 1.0}

    strategy_cls = load_strategy_class(req["strategy_key"])
    spec = resolve_symbol_spec(req["symbol"])

    data = load_data_cached(strategy_cls, req["symbol"], req["dataset_version"], req["date_from"], req["date_to"])
    if data is None:
        raise RuntimeError(
            f"No cached data for {req['symbol']} @ {req['dataset_version']} over "
            f"{req['date_from']} -> {req['date_to']} (needs M1 plus every one of the strategy's "
            f"required_timeframes cached for this symbol/dataset)."
        )

    total_steps = max(data.step_count(), 1)
    strategy = strategy_cls(req.get("params") or {}, spec)
    config = RunConfig(magic=GUI_MAGIC, starting_balance=req["starting_balance"], tie_break=SameBarTieBreak.PESSIMISTIC)

    def on_checkpoint(i: int, partial_result) -> None:
        progress[job_id] = {
            "status": "running", "stage": "simulating",
            "progress_pct": round(min(99.0, i / total_steps * 100.0), 1),
            "detail": f"{len(partial_result.deals)} trades so far",
        }

    checkpoint_interval = max(1, total_steps // 200)
    result = run_backtest(strategy, data, spec, config, on_checkpoint=on_checkpoint, checkpoint_interval=checkpoint_interval)

    progress[job_id] = {"status": "running", "stage": "computing performance metrics", "progress_pct": 99.5}
    stats = compute_stats(result, req["starting_balance"])

    return {
        "request": req,
        "stats": stats_to_dict(stats),
        "equity_curve": downsample_equity_curve(result.equity_curve),
        "trades": deals_to_dicts(result),
        "time_analysis": monthly_yearly_breakdown(result),
        "same_bar_conflicts": result.same_bar_conflicts,
        "bars_processed": total_steps,
    }
