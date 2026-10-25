"""IS/OOS is deliberately NOT an optimization step here (unlike
cli/run_orb_is_oos.py, which searches on IS then validates OOS) --
per the GUI spec this screen just runs the SAME fixed parameter set on
two date slices of one range and compares them, so it's two plain
calls into the existing single-run engine (data_window.load_fold_window
+ backtest_engine.run_backtest + performance.compute_stats), nothing
new. Power users who want a real IS-optimized/OOS-validated run should
use the Walk-Forward screen with optimize_keys set and a single fold
(oos_days spanning the whole OOS range).
"""
from __future__ import annotations

from typing import Any

import pandas as pd

from quant_research.core.backtest_engine import RunConfig, run_backtest
from quant_research.core.fills import SameBarTieBreak
from quant_research.core.performance import compute_stats

from gui.backend.registry import load_strategy_class
from gui.backend.runners.common import downsample_equity_curve, load_data_cached, resolve_symbol_spec, stats_to_dict

GUI_MAGIC = 20260820


def _split_dates(date_from: str, date_to: str, split_pct: float) -> tuple[str, str, str]:
    start, end = pd.Timestamp(date_from), pd.Timestamp(date_to)
    split_point = start + (end - start) * (split_pct / 100.0)
    return start.strftime("%Y-%m-%d"), split_point.strftime("%Y-%m-%d"), end.strftime("%Y-%m-%d")


def _run_one(progress, job_id, stage_label, pct_base, strategy_cls, spec, symbol, dataset_version,
             date_from, date_to, params, starting_balance):
    progress[job_id] = {"status": "running", "stage": f"loading {stage_label} data", "progress_pct": pct_base}
    data = load_data_cached(strategy_cls, symbol, dataset_version, date_from, date_to)
    if data is None:
        raise RuntimeError(f"No cached data for {symbol} @ {dataset_version} over {date_from} -> {date_to}.")
    strategy = strategy_cls(params or {}, spec)
    config = RunConfig(magic=GUI_MAGIC, starting_balance=starting_balance, tie_break=SameBarTieBreak.PESSIMISTIC)

    total_steps = max(data.step_count(), 1)

    def on_checkpoint(i, partial):
        progress[job_id] = {"status": "running", "stage": f"simulating {stage_label}",
                             "progress_pct": round(pct_base + (i / total_steps) * 45.0, 1)}

    result = run_backtest(strategy, data, spec, config, on_checkpoint=on_checkpoint,
                           checkpoint_interval=max(1, total_steps // 100))
    stats = compute_stats(result, starting_balance)
    return result, stats


def run_isoos_job(progress, job_id: str, req: dict[str, Any]) -> dict[str, Any]:
    strategy_cls = load_strategy_class(req["strategy_key"])
    spec = resolve_symbol_spec(req["symbol"])
    is_from, split_point, oos_to = _split_dates(req["date_from"], req["date_to"], req.get("split_pct", 70.0))

    is_result, is_stats = _run_one(progress, job_id, "in-sample", 2.0, strategy_cls, spec, req["symbol"],
                                    req["dataset_version"], is_from, split_point, req.get("params") or {},
                                    req["starting_balance"])
    oos_result, oos_stats = _run_one(progress, job_id, "out-of-sample", 50.0, strategy_cls, spec, req["symbol"],
                                      req["dataset_version"], split_point, oos_to, req.get("params") or {},
                                      req["starting_balance"])

    progress[job_id] = {"status": "running", "stage": "comparing", "progress_pct": 98.0}

    def ratio(oos_v: float, is_v: float) -> float | None:
        if is_v in (0, None) or is_v != is_v:   # zero or NaN
            return None
        return round(oos_v / is_v, 3)

    comparison = {
        "return_ratio": ratio(oos_stats.total_return_pct, is_stats.total_return_pct),
        "profit_factor_ratio": ratio(oos_stats.profit_factor, is_stats.profit_factor),
        "oos_degradation_pct": (round((is_stats.total_return_pct - oos_stats.total_return_pct)
                                       / abs(is_stats.total_return_pct) * 100.0, 1)
                                 if is_stats.total_return_pct not in (0, None) else None),
    }

    return {
        "request": req,
        "is_period": {"from": is_from, "to": split_point},
        "oos_period": {"from": split_point, "to": oos_to},
        "in_sample": {"stats": stats_to_dict(is_stats), "equity_curve": downsample_equity_curve(is_result.equity_curve)},
        "out_of_sample": {"stats": stats_to_dict(oos_stats), "equity_curve": downsample_equity_curve(oos_result.equity_curve)},
        "comparison": comparison,
    }
