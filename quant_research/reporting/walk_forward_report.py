"""Comprehensive walk-forward report generation (Phase B): fold-by-fold
table (train/OOS metrics, robustness, champion params), aggregate
stats, the chained walk-forward equity+drawdown curve, and parameter
evolution across folds -- built from a WalkForwardResult
(optimization/walk_forward.py), reusing reporting/equity_plots.py's
existing plot_equity_curve rather than duplicating chart code.
"""
from __future__ import annotations

import json
from dataclasses import asdict, fields, is_dataclass
from pathlib import Path
from typing import Any

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt

from quant_research.core.backtest_engine import BacktestResult
from quant_research.optimization.walk_forward import WalkForwardResult
from quant_research.reporting.equity_plots import plot_equity_curve


def _stats_dict(stats) -> dict[str, Any]:
    if stats is None:
        return {}
    return {f.name: getattr(stats, f.name) for f in fields(stats)}


def fold_table(result: WalkForwardResult) -> list[dict[str, Any]]:
    rows = []
    for fr in result.folds:
        rows.append({
            "fold_index": fr.fold.index,
            "train_start": str(fr.fold.train_start), "train_end": str(fr.fold.train_end),
            "test_start": str(fr.fold.test_start), "test_end": str(fr.fold.test_end),
            "purged_train_end": str(fr.fold.purged_train_end),
            "embargoed_test_start": str(fr.fold.embargoed_test_start),
            "n_optuna_trials": fr.n_trials,
            "n_completed_trials": fr.n_completed_trials,
            "n_pruned_trials": fr.n_pruned_trials,
            "pct_pruned": (fr.n_pruned_trials / fr.n_trials * 100.0) if fr.n_trials else 0.0,
            "runtime_seconds": fr.runtime_seconds,
            "best_raw_score": fr.best_raw_score,
            "champion_params": dict(fr.champion_params),
            "robustness_score": fr.robustness_score,
            "is_stable_plateau": fr.is_stable_plateau,
            "train_net_profit": fr.train_stats.net_profit, "train_sharpe": fr.train_stats.sharpe,
            "train_trades": fr.train_stats.total_trades,
            "oos_net_profit": fr.oos_stats.net_profit, "oos_sharpe": fr.oos_stats.sharpe,
            "oos_trades": fr.oos_stats.total_trades, "oos_win_rate": fr.oos_stats.win_rate,
            "oos_max_drawdown_pct": fr.oos_stats.max_drawdown_pct,
            "is_oos_degraded_vs_train": fr.oos_stats.sharpe < fr.train_stats.sharpe,
        })
    return rows


def save_fold_table_csv(result: WalkForwardResult, out_path: Path) -> Path:
    rows = fold_table(result)
    out_path = Path(out_path)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    if not rows:
        out_path.write_text("", encoding="utf-8")
        return out_path
    param_keys = sorted(rows[0]["champion_params"].keys())
    header = ["fold_index", "train_start", "train_end", "test_start", "test_end",
              "n_optuna_trials", "n_completed_trials", "n_pruned_trials", "pct_pruned",
              "runtime_seconds", "best_raw_score",
              *[f"param.{k}" for k in param_keys], "robustness_score", "is_stable_plateau",
              "train_net_profit", "train_sharpe", "train_trades",
              "oos_net_profit", "oos_sharpe", "oos_trades", "oos_win_rate", "oos_max_drawdown_pct",
              "is_oos_degraded_vs_train"]
    lines = [",".join(header)]
    for r in rows:
        vals = [r["fold_index"], r["train_start"], r["train_end"], r["test_start"], r["test_end"],
                r["n_optuna_trials"], r["n_completed_trials"], r["n_pruned_trials"], r["pct_pruned"],
                r["runtime_seconds"], r["best_raw_score"],
                *[r["champion_params"].get(k) for k in param_keys],
                r["robustness_score"], r["is_stable_plateau"], r["train_net_profit"], r["train_sharpe"],
                r["train_trades"], r["oos_net_profit"], r["oos_sharpe"], r["oos_trades"], r["oos_win_rate"],
                r["oos_max_drawdown_pct"], r["is_oos_degraded_vs_train"]]
        lines.append(",".join(str(v) for v in vals))
    out_path.write_text("\n".join(lines) + "\n", encoding="utf-8")
    return out_path


def plot_walk_forward_equity_curve(result: WalkForwardResult, out_path: Path) -> Path:
    """Reuses plot_equity_curve (equity + drawdown panel) unmodified by
    packaging the chained OOS equity curve as a BacktestResult."""
    synthetic = BacktestResult(deals=[], equity_curve=result.equity_curve, same_bar_conflicts=0)
    return plot_equity_curve(synthetic, "Walk-Forward OOS Equity Curve", Path(out_path))


def plot_parameter_evolution(result: WalkForwardResult, out_path: Path) -> Path | None:
    """One subplot per numeric optimized parameter, showing its
    champion value fold-over-fold -- the direct visual for "did the
    optimizer keep landing in the same region, or bounce around
    erratically" (an informal companion to the robustness score).
    """
    if not result.folds:
        return None
    numeric_keys = [k for k, v in result.folds[0].champion_params.items() if isinstance(v, (int, float))]
    if not numeric_keys:
        return None

    fig, axes = plt.subplots(len(numeric_keys), 1, figsize=(9, 2.2 * len(numeric_keys)), sharex=True)
    if len(numeric_keys) == 1:
        axes = [axes]
    fold_idx = [fr.fold.index for fr in result.folds]
    for ax, key in zip(axes, numeric_keys):
        values = [fr.champion_params.get(key) for fr in result.folds]
        ax.plot(fold_idx, values, marker="o")
        ax.set_ylabel(key)
        ax.grid(alpha=0.3)
    axes[-1].set_xlabel("Fold index")
    fig.suptitle("Champion Parameter Evolution Across Folds")
    fig.tight_layout()
    out_path = Path(out_path)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    fig.savefig(out_path, dpi=140)
    plt.close(fig)
    return out_path


def plot_fold_oos_metrics(result: WalkForwardResult, out_path: Path) -> Path | None:
    """Fold-by-fold OOS net profit, trade count, and win rate -- the
    "fold-by-fold stats" panel of the report."""
    if not result.folds:
        return None
    idx = [fr.fold.index for fr in result.folds]
    net = [fr.oos_stats.net_profit for fr in result.folds]
    trades = [fr.oos_stats.total_trades for fr in result.folds]
    win_rate = [fr.oos_stats.win_rate for fr in result.folds]

    fig, (ax1, ax2, ax3) = plt.subplots(3, 1, figsize=(9, 7.5), sharex=True)
    colors = ["seagreen" if v >= 0 else "crimson" for v in net]
    ax1.bar(idx, net, color=colors)
    ax1.axhline(0, color="black", linewidth=0.8)
    ax1.set_ylabel("OOS net profit")
    ax1.grid(alpha=0.3)

    ax2.bar(idx, trades, color="steelblue")
    ax2.set_ylabel("OOS trades")
    ax2.grid(alpha=0.3)

    ax3.bar(idx, win_rate, color="darkorange")
    ax3.axhline(50, color="black", linewidth=0.8, linestyle="--", alpha=0.5)
    ax3.set_ylabel("OOS win rate %")
    ax3.set_xlabel("Fold index")
    ax3.grid(alpha=0.3)

    fig.suptitle("Fold-by-Fold Out-of-Sample Metrics")
    fig.tight_layout()
    out_path = Path(out_path)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    fig.savefig(out_path, dpi=140)
    plt.close(fig)
    return out_path


def plot_train_vs_oos_degradation(result: WalkForwardResult, out_path: Path) -> Path | None:
    """Side-by-side train vs OOS Sharpe per fold -- the direct visual for
    IS/OOS degradation (the most immediate overfitting signal)."""
    if not result.folds:
        return None
    idx = [fr.fold.index for fr in result.folds]
    train_sharpe = [fr.train_stats.sharpe for fr in result.folds]
    oos_sharpe = [fr.oos_stats.sharpe for fr in result.folds]

    fig, ax = plt.subplots(figsize=(9, 4.5))
    width = 0.35
    ax.bar([i - width / 2 for i in idx], train_sharpe, width, label="Train (in-sample) Sharpe", color="slategray")
    ax.bar([i + width / 2 for i in idx], oos_sharpe, width, label="OOS Sharpe", color="mediumvioletred")
    ax.axhline(0, color="black", linewidth=0.8)
    ax.set_xlabel("Fold index")
    ax.set_ylabel("Sharpe")
    ax.set_title("In-Sample vs Out-of-Sample Sharpe (Degradation Check)")
    ax.set_xticks(idx)
    ax.legend()
    ax.grid(alpha=0.3)
    fig.tight_layout()
    out_path = Path(out_path)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    fig.savefig(out_path, dpi=140)
    plt.close(fig)
    return out_path


def plot_robustness_scores(result: WalkForwardResult, out_path: Path) -> Path | None:
    """Robustness score per fold's champion, colored by whether it sat
    on a stable plateau vs a narrow peak -- the direct visual for
    "rank by robustness, not highest profit"."""
    if not result.folds:
        return None
    idx = [fr.fold.index for fr in result.folds]
    scores = [fr.robustness_score for fr in result.folds]
    colors = ["seagreen" if fr.is_stable_plateau else "goldenrod" for fr in result.folds]

    fig, ax = plt.subplots(figsize=(9, 4))
    ax.bar(idx, scores, color=colors)
    ax.set_ylim(0, 1.05)
    ax.set_xlabel("Fold index")
    ax.set_ylabel("Robustness score [0,1]")
    ax.set_title("Champion Robustness by Fold (green = stable plateau, amber = narrow peak)")
    ax.set_xticks(idx)
    ax.grid(alpha=0.3)
    fig.tight_layout()
    out_path = Path(out_path)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    fig.savefig(out_path, dpi=140)
    plt.close(fig)
    return out_path


def plot_pruning_efficiency(result: WalkForwardResult, out_path: Path) -> Path | None:
    """Completed vs pruned trial counts per fold -- the direct visual
    for "allow poor-performing parameter sets to be terminated early
    while allowing promising parameter sets to complete normally"."""
    if not result.folds or result.total_trials == 0:
        return None
    idx = [fr.fold.index for fr in result.folds]
    completed = [fr.n_completed_trials for fr in result.folds]
    pruned = [fr.n_pruned_trials for fr in result.folds]

    fig, ax = plt.subplots(figsize=(9, 4.5))
    ax.bar(idx, completed, label="Completed", color="steelblue")
    ax.bar(idx, pruned, bottom=completed, label="Pruned", color="lightcoral")
    ax.set_xlabel("Fold index")
    ax.set_ylabel("Trial count")
    ax.set_title(f"Optuna Trials by Fold ({result.pruned_pct:.1f}% pruned overall, "
                 f"{result.total_runtime_seconds:.1f}s total optimization time)")
    ax.set_xticks(idx)
    ax.legend()
    ax.grid(alpha=0.3)
    fig.tight_layout()
    out_path = Path(out_path)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    fig.savefig(out_path, dpi=140)
    plt.close(fig)
    return out_path


def generate_report(result: WalkForwardResult, out_dir: Path, name: str,
                     experiment_meta: dict[str, Any] | None = None) -> dict[str, Path]:
    """Writes the full report bundle: fold table (JSON + CSV), aggregate
    stats, holdout stats, equity/drawdown plot, parameter evolution
    plot. Returns the paths written.
    """
    out_dir = Path(out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)

    manifest = {
        **(experiment_meta or {}),
        "n_folds": len(result.folds),
        "aggregate_robustness": result.aggregate_robustness,
        "aggregate_oos_stats": _stats_dict(result.aggregate_oos_stats),
        "holdout_stats": _stats_dict(result.holdout_stats),
        "holdout_champion_params": result.holdout_champion_params,
        "total_trials": result.total_trials,
        "total_completed_trials": result.total_completed_trials,
        "total_pruned_trials": result.total_pruned_trials,
        "pruned_pct": result.pruned_pct,
        "total_runtime_seconds": result.total_runtime_seconds,
        "wall_clock_seconds": result.wall_clock_seconds,
        "best_score_overall": result.best_score_overall,
        "folds": fold_table(result),
    }
    json_path = out_dir / f"{name}_report.json"
    json_path.write_text(json.dumps(manifest, indent=2, default=str), encoding="utf-8")

    paths = {"json": json_path}
    paths["fold_csv"] = save_fold_table_csv(result, out_dir / f"{name}_folds.csv")
    if result.equity_curve:
        paths["equity_plot"] = plot_walk_forward_equity_curve(result, out_dir / f"{name}_equity.png")
    param_plot = plot_parameter_evolution(result, out_dir / f"{name}_param_evolution.png")
    if param_plot is not None:
        paths["param_evolution_plot"] = param_plot
    fold_metrics_plot = plot_fold_oos_metrics(result, out_dir / f"{name}_fold_metrics.png")
    if fold_metrics_plot is not None:
        paths["fold_metrics_plot"] = fold_metrics_plot
    degradation_plot = plot_train_vs_oos_degradation(result, out_dir / f"{name}_train_vs_oos.png")
    if degradation_plot is not None:
        paths["train_vs_oos_plot"] = degradation_plot
    robustness_plot = plot_robustness_scores(result, out_dir / f"{name}_robustness.png")
    if robustness_plot is not None:
        paths["robustness_plot"] = robustness_plot
    pruning_plot = plot_pruning_efficiency(result, out_dir / f"{name}_pruning.png")
    if pruning_plot is not None:
        paths["pruning_plot"] = pruning_plot
    return paths
