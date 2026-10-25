"""CLI: benchmarks the walk-forward optimizer with pruning OFF vs ON,
using an IDENTICAL configuration (same folds, same seed, same n_trials,
same objective) for both runs -- the only variable is whether Optuna
pruning is engaged. Reports trial counts, wall-clock time, and the
resulting speedup, per the Phase B/C production-readiness requirement
to benchmark and justify the pruning feature with real numbers rather
than a claimed estimate.

Usage:
    python -m quant_research.cli.run_pruning_benchmark \\
        --symbol NQ.c.0 --dataset-version "GLBX.MDP3_continuous_ohlcv-1m" --clock-tf M5 \\
        --from 2024-01-01 --to 2024-04-01 --mode anchored \\
        --initial-train-days 25 --oos-days 10 --step-days 10 \\
        --optimize trend_threshold_pct,stop_loss_points,long_take_profit_points,short_take_profit_points \\
        --n-trials 20 --lot-mode FIXED_DOLLARS --fixed-dollar-risk 2000 --starting-balance 100000 \\
        --session-timezone America/New_York --market-open 09:30 --no-trade-before 10:30 \\
        --last-entry 15:30 --force-close 15:55
"""
from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

if sys.stdout.encoding and sys.stdout.encoding.lower() != "utf-8":
    sys.stdout.reconfigure(encoding="utf-8")
    sys.stderr.reconfigure(encoding="utf-8")

import pandas as pd

from quant_research.config.symbols import futures_spec
from quant_research.core.backtest_engine import RunConfig
from quant_research.core.fills import SameBarTieBreak
from quant_research.core.timeframe import Timeframe
from quant_research.optimization.data_window import make_cache_window_loader
from quant_research.optimization.folds import WalkForwardConfig
from quant_research.optimization.objective import ObjectiveConfig, ObjectiveWeights
from quant_research.optimization.pruning import PruningConfig
from quant_research.optimization.walk_forward import run_walk_forward
from quant_research.strategies.nas100_vwap_pullback import NAS100VWAPPullbackStrategy

OUT_DIR = Path(__file__).resolve().parents[1] / "runs" / "benchmarks"


def main() -> None:
    p = argparse.ArgumentParser(description="Benchmark walk-forward optimization with pruning off vs on.")
    p.add_argument("--symbol", required=True)
    p.add_argument("--dataset-version", required=True)
    p.add_argument("--clock-tf", default="M5", choices=["M1", "M5", "M15"])
    p.add_argument("--from", dest="date_from", required=True)
    p.add_argument("--to", dest="date_to", required=True)
    p.add_argument("--mode", default="anchored", choices=["anchored", "rolling"])
    p.add_argument("--initial-train-days", type=int, default=25)
    p.add_argument("--oos-days", type=int, default=10)
    p.add_argument("--step-days", type=int, default=10)
    p.add_argument("--purge-hours", type=float, default=12.0)
    p.add_argument("--embargo-hours", type=float, default=12.0)
    p.add_argument("--warmup-days", type=float, default=2.0)
    p.add_argument("--optimize", required=True)
    p.add_argument("--n-trials", type=int, default=20)
    p.add_argument("--seed", type=int, default=1)
    p.add_argument("--starting-balance", type=float, default=100_000.0)
    p.add_argument("--lot-mode", default="FIXED_DOLLARS", choices=["FIXED_LOTS", "FIXED_DOLLARS", "PERCENT_EQUITY"])
    p.add_argument("--fixed-dollar-risk", type=float, default=2000.0)
    p.add_argument("--session-timezone", default=None)
    p.add_argument("--market-open", default=None)
    p.add_argument("--no-trade-before", default=None)
    p.add_argument("--last-entry", default=None)
    p.add_argument("--force-close", default=None)
    p.add_argument("--pruner", default="median", choices=["median", "successive_halving", "hyperband"])
    p.add_argument("--pruning-checkpoints", type=int, default=4)
    p.add_argument("--pruning-startup-trials", type=int, default=5)
    args = p.parse_args()

    spec = futures_spec(args.symbol)
    clock_tf = Timeframe(args.clock_tf)
    window_loader = make_cache_window_loader(NAS100VWAPPullbackStrategy, args.symbol, args.dataset_version, clock_tf)

    wf_config = WalkForwardConfig(
        mode=args.mode, initial_train=pd.DateOffset(days=args.initial_train_days),
        oos_period=pd.DateOffset(days=args.oos_days), step=pd.DateOffset(days=args.step_days),
        purge=pd.Timedelta(hours=args.purge_hours), embargo=pd.Timedelta(hours=args.embargo_hours),
        warmup=pd.Timedelta(days=args.warmup_days),
    )
    fixed_params: dict = {"lot_mode": args.lot_mode, "fixed_dollar_risk": args.fixed_dollar_risk}
    if args.session_timezone:
        fixed_params["session_timezone"] = args.session_timezone
        for attr, key in [("market_open", "market_open_time"), ("no_trade_before", "no_trade_before_time"),
                           ("last_entry", "last_entry_time"), ("force_close", "force_close_time")]:
            v = getattr(args, attr)
            if v:
                fixed_params[key] = v

    objective_config = ObjectiveConfig(weights=ObjectiveWeights(), starting_balance=args.starting_balance)
    run_config_template = RunConfig(magic=20260808, starting_balance=args.starting_balance,
                                     tie_break=SameBarTieBreak.PESSIMISTIC)
    optimize_keys = [k.strip() for k in args.optimize.split(",") if k.strip()]

    common = dict(
        strategy_cls=NAS100VWAPPullbackStrategy, spec=spec, wf_config=wf_config, optimize_keys=optimize_keys,
        n_trials=args.n_trials, objective_config=objective_config, run_config_template=run_config_template,
        data_start=args.date_from, data_end=args.date_to, window_loader=window_loader,
        fixed_params=fixed_params, seed=args.seed,
    )

    print(f"=== Pruning benchmark: {args.symbol} [{args.clock_tf}] {args.date_from}->{args.date_to} "
          f"({args.mode}), {len(optimize_keys)} params, n_trials={args.n_trials}/fold ===\n")

    print(">>> Run 1/2: pruning OFF (baseline)")
    baseline = run_walk_forward(**common, pruning_config=PruningConfig(enabled=False))
    print(f"    wall clock: {baseline.wall_clock_seconds:.2f}s  "
          f"trials: {baseline.total_trials} (all completed)  "
          f"best score: {baseline.best_score_overall}")

    print(f"\n>>> Run 2/2: pruning ON ({args.pruner})")
    pruning_config = PruningConfig(enabled=True, pruner=args.pruner, n_checkpoints=args.pruning_checkpoints,
                                    n_startup_trials=args.pruning_startup_trials)
    pruned = run_walk_forward(**common, pruning_config=pruning_config)
    print(f"    wall clock: {pruned.wall_clock_seconds:.2f}s  "
          f"trials: {pruned.total_trials} ({pruned.total_completed_trials} completed, "
          f"{pruned.total_pruned_trials} pruned, {pruned.pruned_pct:.1f}%)  "
          f"best score: {pruned.best_score_overall}")

    speedup = (baseline.wall_clock_seconds / pruned.wall_clock_seconds) if pruned.wall_clock_seconds else float("nan")
    time_saved_pct = (1 - pruned.wall_clock_seconds / baseline.wall_clock_seconds) * 100.0 if baseline.wall_clock_seconds else 0.0

    print(f"\n=== Result ===")
    print(f"Baseline (no pruning):  {baseline.wall_clock_seconds:.2f}s, {baseline.total_trials} trials")
    print(f"Pruned ({args.pruner}):        {pruned.wall_clock_seconds:.2f}s, {pruned.total_trials} trials "
          f"({pruned.pruned_pct:.1f}% pruned)")
    print(f"Wall-clock speedup: {speedup:.2f}x   ({time_saved_pct:.1f}% runtime reduction)")

    champion_match = [fb.champion_params == fp.champion_params for fb, fp in zip(baseline.folds, pruned.folds)]
    print(f"Champion params identical between runs (fold-by-fold): {champion_match}")
    if baseline.aggregate_oos_stats and pruned.aggregate_oos_stats:
        print(f"Baseline aggregate OOS net profit: {baseline.aggregate_oos_stats.net_profit:.2f}  "
              f"Sharpe: {baseline.aggregate_oos_stats.sharpe:.2f}")
        print(f"Pruned   aggregate OOS net profit: {pruned.aggregate_oos_stats.net_profit:.2f}  "
              f"Sharpe: {pruned.aggregate_oos_stats.sharpe:.2f}")

    OUT_DIR.mkdir(parents=True, exist_ok=True)
    summary = {
        "symbol": args.symbol, "date_from": args.date_from, "date_to": args.date_to, "mode": args.mode,
        "optimize_keys": optimize_keys, "n_trials_per_fold": args.n_trials, "pruner": args.pruner,
        "baseline_wall_clock_seconds": baseline.wall_clock_seconds, "baseline_total_trials": baseline.total_trials,
        "pruned_wall_clock_seconds": pruned.wall_clock_seconds, "pruned_total_trials": pruned.total_trials,
        "pruned_completed_trials": pruned.total_completed_trials, "pruned_pruned_trials": pruned.total_pruned_trials,
        "pruned_pct": pruned.pruned_pct, "speedup_x": speedup, "time_saved_pct": time_saved_pct,
        "champion_params_identical_per_fold": champion_match,
        "baseline_aggregate_net_profit": baseline.aggregate_oos_stats.net_profit if baseline.aggregate_oos_stats else None,
        "pruned_aggregate_net_profit": pruned.aggregate_oos_stats.net_profit if pruned.aggregate_oos_stats else None,
    }
    out_path = OUT_DIR / "pruning_benchmark.json"
    out_path.write_text(json.dumps(summary, indent=2, default=str), encoding="utf-8")
    print(f"\nSummary written to {out_path}")


if __name__ == "__main__":
    main()
