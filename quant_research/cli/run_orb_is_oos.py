"""CLI: ORB in-sample optimization + out-of-sample validation -- a
SINGLE fixed train/test split (not optimization/walk_forward.py's
multi-fold rolling/anchored machinery, per explicit instruction: this
project's usual walk-forward module still does exactly the reusable
work this script needs -- Optuna search space from param_space()
(optuna_search.suggest_params), the multi-metric objective
(objective.weighted_score), optional checkpoint-based pruning
(pruning.py), and the train-window backtest runner
(walk_forward._run_window) -- it is only the FOLD GENERATION /
multi-window orchestration in walk_forward.py that this script
deliberately does not use.

Unlike walk_forward.py's champion-per-fold selection (one strategy
picked via a robustness-aware score, then validated OOS), this script
reports the TOP-K in-sample trials by raw objective score, each
independently re-run on the OOS window -- so a human can see how
several good-but-different in-sample parameter sets actually hold up
out of sample, rather than trusting a single automated pick.

Optimizes exactly six parameters (as specified): sl_mode (range-edge
stop on/off), fixed_sl_points, tp_mode (fixed points vs risk:reward),
fixed_tp_points, tp_risk_reward, and max_trades_per_day. Every other
ORBScalperStrategy parameter stays at its param_space() default for
every trial.

Multi-process parallel search: an Optuna study backed by SQLite
(resumable, inspectable with any Optuna-compatible tool) is shared by
N worker OS processes (ProcessPoolExecutor, mirroring walk_forward.py's
own cross-fold parallelism pattern) -- true parallelism, not
threading, since the per-trial cost is a CPU-bound pure-Python
backtest loop that would not benefit from Optuna's thread-based n_jobs.

Usage:
    python -m quant_research.cli.run_orb_is_oos \\
        --symbol NQ.c.0 --dataset-version "GLBX.MDP3_continuous_ohlcv-1m" \\
        --is-from 2020-01-01 --is-to 2024-01-01 \\
        --oos-from 2025-01-01 --oos-to 2026-08-09 \\
        --n-trials 60 --n-workers 3 --top-k 5
"""
from __future__ import annotations

import argparse
import json
import sys
import time
from concurrent.futures import ProcessPoolExecutor, as_completed
from dataclasses import asdict
from datetime import datetime
from pathlib import Path
from typing import Any, Optional

if sys.stdout.encoding and sys.stdout.encoding.lower() != "utf-8":
    sys.stdout.reconfigure(encoding="utf-8")
    sys.stderr.reconfigure(encoding="utf-8")

import optuna
import pandas as pd

from quant_research.config.symbols import futures_spec
from quant_research.core.backtest_engine import RunConfig
from quant_research.core.fills import SameBarTieBreak
from quant_research.core.performance import compute_stats
from quant_research.core.timeframe import Timeframe
from quant_research.optimization.data_window import load_fold_window
from quant_research.optimization.objective import ObjectiveConfig, weighted_score
from quant_research.optimization.optuna_search import RangeOverride, suggest_params
from quant_research.optimization.pruning import PruningConfig, build_pruner
from quant_research.optimization.walk_forward import _rebase_from, _run_window
from quant_research.strategies.orb_scalper import ORBScalperStrategy

optuna.logging.set_verbosity(optuna.logging.WARNING)

OUT_DIR = Path(__file__).resolve().parents[1] / "runs" / "orb_is_oos"
STORAGE_DIR = Path(__file__).resolve().parents[1] / "runs" / "optuna_storage"

OPTIMIZE_KEYS = ["sl_mode", "fixed_sl_points", "tp_mode", "fixed_tp_points", "tp_risk_reward", "max_trades_per_day"]

RANGE_OVERRIDES = {
    "fixed_sl_points": RangeOverride(low=50, high=100, step=5),
    "fixed_tp_points": RangeOverride(low=20, high=100, step=5),
    "tp_risk_reward": RangeOverride(low=0.20, high=2.0, step=0.20),
    "max_trades_per_day": RangeOverride(low=1, high=4, step=1),
}


def _worker(worker_id: int, n_trials: int, seed: int, symbol: str, dataset_version: str,
            is_from: str, is_to: str, fixed_params: dict[str, Any],
            objective_config: ObjectiveConfig, pruning_config: PruningConfig,
            starting_balance: float, storage_url: str, study_name: str) -> int:
    """Picklable, module-level (ProcessPoolExecutor requirement, same
    reason walk_forward._compute_fold is module-level): loads its OWN
    copy of the IS window, attaches to the SHARED SQLite study, and
    runs its share of the trial budget.
    """
    spec = futures_spec(symbol)
    param_space = ORBScalperStrategy.param_space()
    train_data = load_fold_window(ORBScalperStrategy, symbol, dataset_version, Timeframe.M1, is_from, is_to)
    if train_data is None:
        raise RuntimeError(f"worker {worker_id}: no cached IS data for {symbol} {is_from} -> {is_to}")

    pruner_enabled = pruning_config is not None and pruning_config.enabled
    is_from_ts = pd.Timestamp(is_from)

    def _objective(trial: optuna.Trial) -> float:
        params = {**fixed_params, **suggest_params(trial, param_space, OPTIMIZE_KEYS, RANGE_OVERRIDES)}
        run_config = RunConfig(magic=20260813, starting_balance=starting_balance, tie_break=SameBarTieBreak.PESSIMISTIC)

        on_checkpoint = None
        checkpoint_interval = None
        if pruner_enabled:
            n_bars = train_data.step_count()
            checkpoint_interval = max(1, n_bars // pruning_config.n_checkpoints)

            def on_checkpoint(i, partial_result):
                filtered = _rebase_from(partial_result, is_from_ts)
                partial_stats = compute_stats(filtered, starting_balance)
                score = weighted_score(partial_stats, objective_config)
                trial.report(score, i // checkpoint_interval)
                if trial.should_prune():
                    raise optuna.TrialPruned()

        _result, stats = _run_window(ORBScalperStrategy, params, train_data, spec, run_config,
                                      is_from_ts, on_checkpoint=on_checkpoint, checkpoint_interval=checkpoint_interval)
        score = weighted_score(stats, objective_config)
        trial.set_user_attr("params", dict(params))
        trial.set_user_attr("stats", asdict(stats))
        return score

    study = optuna.load_study(study_name=study_name, storage=storage_url,
                               sampler=optuna.samplers.TPESampler(seed=seed + worker_id))
    study.optimize(_objective, n_trials=n_trials, show_progress_bar=False)
    return worker_id


def _fmt_row(label: str, stats: dict) -> str:
    return (f"  {label}: trades={stats['total_trades']:4d}  win%={stats['win_rate']:5.1f}  "
            f"PF={stats['profit_factor']:5.2f}  sharpe={stats['sharpe']:6.2f}  "
            f"maxDD%={stats['max_drawdown_pct']:6.1f}  netP=${stats['net_profit']:>10,.0f}  "
            f"CAGR%={stats['cagr']:6.1f}")


def main() -> None:
    p = argparse.ArgumentParser(description="ORB in-sample Optuna search + out-of-sample validation (single split).")
    p.add_argument("--symbol", default="NQ.c.0")
    p.add_argument("--dataset-version", default="GLBX.MDP3_continuous_ohlcv-1m")
    p.add_argument("--is-from", default="2020-01-01")
    p.add_argument("--is-to", default="2024-01-01")
    p.add_argument("--oos-from", default="2025-01-01")
    p.add_argument("--oos-to", default="2026-08-09")
    p.add_argument("--n-trials", type=int, default=60)
    p.add_argument("--n-workers", type=int, default=3)
    p.add_argument("--top-k", type=int, default=5)
    p.add_argument("--seed", type=int, default=42)
    p.add_argument("--starting-balance", type=float, default=100_000.0)
    p.add_argument("--no-pruning", action="store_true", default=False)
    p.add_argument("--name", default="orb_is_oos")
    args = p.parse_args()

    OUT_DIR.mkdir(parents=True, exist_ok=True)
    STORAGE_DIR.mkdir(parents=True, exist_ok=True)
    stamp = datetime.now().strftime("%Y%m%d_%H%M%S")
    study_name = f"{args.name}_{stamp}"
    storage_url = f"sqlite:///{(STORAGE_DIR / (study_name + '.db')).as_posix()}"

    fixed_params: dict[str, Any] = {}   # every OTHER param stays at ORBScalperStrategy's own default
    objective_config = ObjectiveConfig(starting_balance=args.starting_balance)
    pruning_config = PruningConfig(enabled=not args.no_pruning, pruner="median", n_checkpoints=4)

    print(f"=== ORB IS/OOS optimization: {args.symbol} ===")
    print(f"IS  (optimize): {args.is_from} -> {args.is_to}")
    print(f"OOS (validate): {args.oos_from} -> {args.oos_to}")
    print(f"Optimize keys: {OPTIMIZE_KEYS}")
    print(f"Range overrides: {RANGE_OVERRIDES}")
    print(f"n_trials={args.n_trials} across n_workers={args.n_workers}, "
          f"pruning={'on (median, 4 checkpoints)' if pruning_config.enabled else 'off'}")
    print(f"Study: {study_name}\nStorage: {storage_url}")

    optuna.create_study(study_name=study_name, storage=storage_url, direction="maximize", load_if_exists=True)

    t0 = time.perf_counter()
    per_worker = [args.n_trials // args.n_workers + (1 if i < args.n_trials % args.n_workers else 0)
                  for i in range(args.n_workers)]

    with ProcessPoolExecutor(max_workers=args.n_workers) as ex:
        futures = [ex.submit(_worker, i, per_worker[i], args.seed, args.symbol, args.dataset_version,
                              args.is_from, args.is_to, fixed_params, objective_config, pruning_config,
                              args.starting_balance, storage_url, study_name)
                   for i in range(args.n_workers) if per_worker[i] > 0]
        for f in as_completed(futures):
            f.result()

    is_elapsed_min = (time.perf_counter() - t0) / 60.0
    print(f"\nIS optimization done in {is_elapsed_min:.1f} min.")

    study = optuna.load_study(study_name=study_name, storage=storage_url)
    completed = [t for t in study.trials if t.state == optuna.trial.TrialState.COMPLETE]
    pruned = [t for t in study.trials if t.state == optuna.trial.TrialState.PRUNED]
    print(f"Trials: {len(completed)} completed, {len(pruned)} pruned, {len(study.trials)} total.")
    if not completed:
        raise SystemExit("No completed trials -- nothing to select or validate.")

    # De-dupe by params (the grid is coarse enough that TPE can resample
    # the same point), keeping each distinct param set's best score.
    best_by_params: dict[tuple, optuna.trial.FrozenTrial] = {}
    for t in completed:
        key = tuple(sorted(t.user_attrs["params"].items()))
        if key not in best_by_params or t.value > best_by_params[key].value:
            best_by_params[key] = t
    ranked = sorted(best_by_params.values(), key=lambda t: t.value, reverse=True)
    top = ranked[: args.top_k]

    spec = futures_spec(args.symbol)
    oos_data = load_fold_window(ORBScalperStrategy, args.symbol, args.dataset_version, Timeframe.M1,
                                 args.oos_from, args.oos_to)
    if oos_data is None:
        raise SystemExit(f"No cached OOS data for {args.symbol} {args.oos_from} -> {args.oos_to}")

    print(f"\n=== Top {len(top)} distinct in-sample parameter sets -> out-of-sample validation ===")
    oos_from_ts = pd.Timestamp(args.oos_from)
    report = []
    for rank, t in enumerate(top, start=1):
        params = t.user_attrs["params"]
        is_stats = t.user_attrs["stats"]
        run_config = RunConfig(magic=20260813, starting_balance=args.starting_balance, tie_break=SameBarTieBreak.PESSIMISTIC)
        _oos_result, oos_stats = _run_window(ORBScalperStrategy, params, oos_data, spec, run_config, oos_from_ts)
        oos_stats_dict = asdict(oos_stats)

        print(f"\n--- #{rank}  IS score={t.value:.4f}  (trial #{t.number}) ---")
        print(f"  params: {params}")
        print(_fmt_row("IS ", is_stats))
        print(_fmt_row("OOS", oos_stats_dict))
        report.append({"rank": rank, "is_score": t.value, "trial_number": t.number, "params": params,
                        "is_stats": is_stats, "oos_stats": oos_stats_dict})

    stamp2 = datetime.now().strftime("%Y%m%d_%H%M%S")
    out_path = OUT_DIR / f"{args.name}_{stamp2}_report.json"
    out_path.write_text(json.dumps({
        "symbol": args.symbol, "is_range": [args.is_from, args.is_to], "oos_range": [args.oos_from, args.oos_to],
        "optimize_keys": OPTIMIZE_KEYS,
        "range_overrides": {k: asdict(v) for k, v in RANGE_OVERRIDES.items()},
        "n_trials": args.n_trials, "n_workers": args.n_workers, "n_completed": len(completed), "n_pruned": len(pruned),
        "study_name": study_name, "storage_url": storage_url, "is_elapsed_minutes": is_elapsed_min,
        "results": report,
    }, indent=2, default=str), encoding="utf-8")
    print(f"\nFull report written to {out_path}")


if __name__ == "__main__":
    main()
