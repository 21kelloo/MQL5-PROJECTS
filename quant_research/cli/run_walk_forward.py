"""CLI: professional walk-forward optimization (Phase B) against cached
provider data -- anchored/rolling folds, independent per-fold Optuna
search, robustness-aware champion selection, chained OOS equity curve,
full report bundle, and a persisted experiment-database record.

Usage (matches the NQ.c.0 / Databento validation demo):
    python -m quant_research.cli.run_walk_forward \\
        --symbol NQ.c.0 --dataset-version "GLBX.MDP3_continuous_ohlcv-1m" --clock-tf M5 \\
        --from 2024-01-01 --to 2024-07-01 --mode anchored \\
        --initial-train-days 42 --oos-days 14 --step-days 14 \\
        --purge-hours 24 --embargo-hours 24 --warmup-days 3 \\
        --optimize trend_threshold_pct,stop_loss_points --n-trials 12 \\
        --lot-mode FIXED_DOLLARS --fixed-dollar-risk 2000 --starting-balance 100000 \\
        --session-timezone America/New_York --market-open 09:30 --no-trade-before 10:30 \\
        --last-entry 15:30 --force-close 15:55
"""
from __future__ import annotations

import argparse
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
from quant_research.optimization import experiment_db
from quant_research.optimization.data_window import make_cache_window_loader
from quant_research.optimization.folds import WalkForwardConfig
from quant_research.optimization.objective import ObjectiveConfig, ObjectiveWeights
from quant_research.optimization.optuna_search import RangeOverride
from quant_research.optimization.pruning import PruningConfig
from quant_research.optimization.walk_forward import run_walk_forward
from quant_research.reporting.walk_forward_report import generate_report
from quant_research.strategies.nas100_vwap_pullback import NAS100VWAPPullbackStrategy

OUT_DIR = Path(__file__).resolve().parents[1] / "runs"


def main() -> None:
    p = argparse.ArgumentParser(description="Walk-forward optimization over cached provider data.")
    p.add_argument("--symbol", required=True)
    p.add_argument("--dataset-version", required=True, help="cache key -- see data/cache.py / provider symbol_info()")
    p.add_argument("--clock-tf", default="M1", choices=["M1", "M5", "M15"])
    p.add_argument("--from", dest="date_from", required=True)
    p.add_argument("--to", dest="date_to", required=True)

    p.add_argument("--mode", default="anchored", choices=["anchored", "rolling"])
    p.add_argument("--initial-train-days", type=int, default=180)
    p.add_argument("--oos-days", type=int, default=30)
    p.add_argument("--step-days", type=int, default=30)
    p.add_argument("--purge-hours", type=float, default=24.0)
    p.add_argument("--embargo-hours", type=float, default=24.0)
    p.add_argument("--warmup-days", type=float, default=3.0)
    p.add_argument("--final-holdout-days", type=int, default=0)

    p.add_argument("--optimize", required=True, help="comma-separated param_space() keys to optimize")
    p.add_argument("--param-range", action="append", default=[],
                    help="per-run search-range override, repeatable: key:low:high:step "
                         "(does not modify the strategy's own param_space() declaration; "
                         "e.g. --param-range stop_loss_points:10:100:1)")
    p.add_argument("--n-trials", type=int, default=50)
    p.add_argument("--seed", type=int, default=42)

    p.add_argument("--starting-balance", type=float, default=100_000.0)
    p.add_argument("--lot-mode", default="FIXED_LOTS", choices=["FIXED_LOTS", "FIXED_DOLLARS", "PERCENT_EQUITY"])
    p.add_argument("--fixed-dollar-risk", type=float, default=None)
    p.add_argument("--risk-percent", type=float, default=None)

    p.add_argument("--session-timezone", default=None, help="IANA name, e.g. America/New_York (opt-in zoneinfo session mode)")
    p.add_argument("--market-open", default=None)
    p.add_argument("--no-trade-before", default=None)
    p.add_argument("--last-entry", default=None)
    p.add_argument("--force-close", default=None)

    p.add_argument("--enable-pruning", action="store_true", help="enable Optuna pruning (disabled by default)")
    p.add_argument("--pruner", default="median", choices=["median", "successive_halving", "hyperband", "none"])
    p.add_argument("--pruning-checkpoints", type=int, default=4)
    p.add_argument("--pruning-startup-trials", type=int, default=5)
    p.add_argument("--pruning-warmup-steps", type=int, default=1)
    p.add_argument("--pruning-min-resource", type=int, default=1)
    p.add_argument("--pruning-reduction-factor", type=int, default=3)

    p.add_argument("--max-workers", type=int, default=None,
                    help="run folds across this many parallel processes (default: sequential)")

    p.add_argument("--name", default="wfo_run")
    args = p.parse_args()

    spec = futures_spec(args.symbol)
    clock_tf = Timeframe(args.clock_tf)
    window_loader = make_cache_window_loader(NAS100VWAPPullbackStrategy, args.symbol, args.dataset_version, clock_tf)

    wf_config = WalkForwardConfig(
        mode=args.mode,
        initial_train=pd.DateOffset(days=args.initial_train_days),
        oos_period=pd.DateOffset(days=args.oos_days),
        step=pd.DateOffset(days=args.step_days),
        purge=pd.Timedelta(hours=args.purge_hours),
        embargo=pd.Timedelta(hours=args.embargo_hours),
        warmup=pd.Timedelta(days=args.warmup_days),
        final_holdout=pd.DateOffset(days=args.final_holdout_days) if args.final_holdout_days else None,
    )

    fixed_params: dict = {"lot_mode": args.lot_mode}
    if args.fixed_dollar_risk is not None:
        fixed_params["fixed_dollar_risk"] = args.fixed_dollar_risk
    if args.risk_percent is not None:
        fixed_params["risk_percent"] = args.risk_percent
    if args.session_timezone:
        fixed_params["session_timezone"] = args.session_timezone
        if args.market_open:
            fixed_params["market_open_time"] = args.market_open
        if args.no_trade_before:
            fixed_params["no_trade_before_time"] = args.no_trade_before
        if args.last_entry:
            fixed_params["last_entry_time"] = args.last_entry
        if args.force_close:
            fixed_params["force_close_time"] = args.force_close

    objective_config = ObjectiveConfig(weights=ObjectiveWeights(), starting_balance=args.starting_balance)
    run_config_template = RunConfig(magic=20260808, starting_balance=args.starting_balance,
                                     tie_break=SameBarTieBreak.PESSIMISTIC)
    optimize_keys = [k.strip() for k in args.optimize.split(",") if k.strip()]

    range_overrides: dict = {}
    for spec_str in args.param_range:
        parts = spec_str.split(":")
        if len(parts) != 4:
            raise SystemExit(f"--param-range must be key:low:high:step, got {spec_str!r}")
        key, low, high, step = parts
        range_overrides[key] = RangeOverride(low=float(low), high=float(high), step=float(step))

    pruning_config = PruningConfig(
        enabled=args.enable_pruning, pruner=args.pruner, n_checkpoints=args.pruning_checkpoints,
        n_startup_trials=args.pruning_startup_trials, n_warmup_steps=args.pruning_warmup_steps,
        min_resource=args.pruning_min_resource, reduction_factor=args.pruning_reduction_factor,
    )

    def _on_fold(fr):
        print(f"  Fold {fr.fold.index}: train {fr.fold.train_start.date()}->{fr.fold.train_end.date()} "
              f"test {fr.fold.test_start.date()}->{fr.fold.test_end.date()}  "
              f"trials={fr.n_trials}  champion={fr.champion_params}  "
              f"robustness={fr.robustness_score:.3f}  plateau={fr.is_stable_plateau}  "
              f"OOS: trades={fr.oos_stats.total_trades} net={fr.oos_stats.net_profit:.2f} "
              f"sharpe={fr.oos_stats.sharpe:.2f}")

    print(f"=== Walk-forward: {args.symbol} [{args.clock_tf}] {args.date_from} -> {args.date_to} "
          f"({args.mode}) === pruning={'on/' + args.pruner if args.enable_pruning else 'off'} "
          f"max_workers={args.max_workers or 1}")
    result = run_walk_forward(
        NAS100VWAPPullbackStrategy, spec, wf_config, optimize_keys, args.n_trials, objective_config,
        run_config_template, args.date_from, args.date_to, window_loader,
        fixed_params=fixed_params, seed=args.seed, on_fold_complete=_on_fold,
        pruning_config=pruning_config, max_workers=args.max_workers, range_overrides=range_overrides or None,
    )

    print(f"\n=== Aggregate ({len(result.folds)} folds) ===")
    if result.aggregate_oos_stats:
        s = result.aggregate_oos_stats
        print(f"OOS trades: {s.total_trades}  win rate: {s.win_rate:.1f}%  net profit: {s.net_profit:.2f}  "
              f"profit factor: {s.profit_factor:.2f}  sharpe: {s.sharpe:.2f}  max DD: {s.max_drawdown_pct:.2f}%")
    print(f"Mean fold robustness: {result.aggregate_robustness:.3f}")
    if result.holdout_stats:
        h = result.holdout_stats
        print(f"Holdout: trades={h.total_trades} net={h.net_profit:.2f} sharpe={h.sharpe:.2f}")
    print(f"Trials: {result.total_trials} total, {result.total_completed_trials} completed, "
          f"{result.total_pruned_trials} pruned ({result.pruned_pct:.1f}%)")
    print(f"Optimization time: {result.total_runtime_seconds:.1f}s (sum across folds), "
          f"wall clock: {result.wall_clock_seconds:.1f}s")
    print(f"Best objective score (any trial): {result.best_score_overall}")

    out_dir = OUT_DIR / "walk_forward"
    paths = generate_report(result, out_dir, args.name, experiment_meta={
        "symbol": args.symbol, "provider": args.dataset_version, "clock_tf": args.clock_tf,
        "optimize_keys": optimize_keys, "fixed_params": fixed_params,
        "range_overrides": {k: vars(v) for k, v in range_overrides.items()},
    })
    print("\nReport written:")
    for k, v in paths.items():
        print(f"  {k}: {v}")

    conn = experiment_db.get_connection()
    exp_id = experiment_db.save_experiment(
        conn, strategy="NAS100VWAPPullbackStrategy", symbol=args.symbol, provider=args.dataset_version,
        dataset_version=args.dataset_version,
        config={"wf_config": args.mode, "initial_train_days": args.initial_train_days,
                "oos_days": args.oos_days, "step_days": args.step_days, "n_trials": args.n_trials,
                "optimize_keys": optimize_keys, "fixed_params": fixed_params,
                "range_overrides": {k: vars(v) for k, v in range_overrides.items()},
                "pruning_enabled": args.enable_pruning, "pruner": args.pruner if args.enable_pruning else None,
                "max_workers": args.max_workers,
                "total_trials": result.total_trials, "total_pruned_trials": result.total_pruned_trials,
                "wall_clock_seconds": result.wall_clock_seconds},
        aggregate_metrics={k: getattr(result.aggregate_oos_stats, k) for k in
                            ("net_profit", "sharpe", "win_rate", "profit_factor", "max_drawdown_pct")}
        if result.aggregate_oos_stats else {},
        robustness_score=result.aggregate_robustness,
        champion_params=result.folds[-1].champion_params if result.folds else {},
    )
    for fr in result.folds:
        experiment_db.save_fold(
            conn, experiment_id=exp_id, fold_index=fr.fold.index,
            train_start=str(fr.fold.train_start), train_end=str(fr.fold.train_end),
            test_start=str(fr.fold.test_start), test_end=str(fr.fold.test_end),
            n_optuna_trials=fr.n_trials, champion_params=fr.champion_params,
            train_metrics={"net_profit": fr.train_stats.net_profit, "sharpe": fr.train_stats.sharpe},
            oos_metrics={"net_profit": fr.oos_stats.net_profit, "sharpe": fr.oos_stats.sharpe,
                         "trades": fr.oos_stats.total_trades},
            robustness_score=fr.robustness_score,
        )
    print(f"\nExperiment saved: id={exp_id} (db: {experiment_db.DEFAULT_DB_PATH})")


if __name__ == "__main__":
    main()
