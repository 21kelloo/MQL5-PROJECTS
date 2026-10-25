"""Walk-forward optimization orchestrator (Phase B, extended for
production scale): ties together fold generation (optimization/
folds.py), per-fold data windows (optimization/data_window.py), Optuna
search (optimization/optuna_search.py) with OPTIONAL pruning
(optimization/pruning.py), the configurable multi-metric objective
(optimization/objective.py), robustness-aware champion selection
(optimization/robustness.py), and the experiment database
(optimization/experiment_db.py) -- without any modification to the
core simulation logic in core/backtest_engine.py (only an additive,
opt-in checkpoint hook was added there).

Each fold's full computation (train-window optimization + OOS
evaluation) is a single, independent, picklable-argument function call
(_compute_fold) that never depends on any OTHER fold's outcome -- every
fold's train/OOS backtests use the SAME nominal starting balance
(run_config_template.starting_balance), not a running balance chained
from the previous fold. This is what makes cross-fold parallelism
(max_workers > 1) safe: folds are mathematically independent (each
optimizes and evaluates entirely within its own date range), so
computing them in parallel changes nothing about what gets searched,
selected, or scored. The continuous, compounding walk-forward equity
curve investors actually care about is reconstructed afterward as a
cheap, purely additive post-processing pass (chain_equity_curves) --
for FIXED_LOTS/FIXED_DOLLARS position sizing (this framework's
production configuration) this produces EXACTLY the same numbers as
sequential balance-chaining, since neither trade decisions nor sizing
ever depend on the account's current balance in those modes. Only
PERCENT_EQUITY sizing would see a (small, expected) difference, since
its lot size legitimately depends on the balance at the time of entry;
this is documented rather than hidden.
"""
from __future__ import annotations

import time
from concurrent.futures import ProcessPoolExecutor, as_completed
from dataclasses import dataclass, field
from typing import Any, Callable, Optional

import numpy as np
import optuna
import pandas as pd

from quant_research.core.backtest_engine import BacktestResult, EquityPoint, RunConfig, run_backtest
from quant_research.core.bar_data import MultiTimeframeData
from quant_research.core.broker_model import SymbolSpec
from quant_research.core.performance import PerformanceStats, compute_stats
from quant_research.core.strategy_base import StrategyBase
from quant_research.optimization.data_window import WindowLoader
from quant_research.optimization.folds import Fold, WalkForwardConfig, generate_folds
from quant_research.optimization.objective import ObjectiveConfig, weighted_score
from quant_research.optimization.optuna_search import RangeOverride, suggest_params
from quant_research.optimization.pruning import PruningConfig, build_pruner
from quant_research.optimization.robustness import RobustnessResult, TrialRecord, compute_robustness, select_champion

optuna.logging.set_verbosity(optuna.logging.WARNING)


def _rebase_from(result: BacktestResult, cutoff) -> BacktestResult:
    """Drops every deal/equity point before `cutoff`, and rebases the
    retained equity curve so it starts clean at the run's own starting
    balance -- subtracting out any P&L realized during a pre-cutoff
    warm-up sub-window, so a (structurally possible, if uncommon) trade
    taken purely during state-hydration never contaminates the fold's
    official train/OOS metrics.
    """
    cutoff_ts = pd.Timestamp(cutoff)
    pre_cutoff_pnl = sum(d.net_profit for d in result.deals if pd.Timestamp(d.open_time) < cutoff_ts)
    deals = [d for d in result.deals if pd.Timestamp(d.open_time) >= cutoff_ts]
    kept = [e for e in result.equity_curve if pd.Timestamp(e.time) >= cutoff_ts]
    rebased = [EquityPoint(time=e.time, balance=e.balance - pre_cutoff_pnl, equity=e.equity - pre_cutoff_pnl)
               for e in kept]
    return BacktestResult(deals=deals, equity_curve=rebased, same_bar_conflicts=result.same_bar_conflicts)


def _run_window(strategy_cls: type[StrategyBase], params: dict, data: MultiTimeframeData, spec: SymbolSpec,
                 run_config: RunConfig, measure_from,
                 on_checkpoint: Optional[Callable] = None,
                 checkpoint_interval: Optional[int] = None) -> tuple[BacktestResult, PerformanceStats]:
    strategy = strategy_cls(params, spec)
    full_result = run_backtest(strategy, data, spec, run_config,
                                on_checkpoint=on_checkpoint, checkpoint_interval=checkpoint_interval)
    result = _rebase_from(full_result, measure_from)
    stats = compute_stats(result, run_config.starting_balance)
    return result, stats


@dataclass
class FoldResult:
    fold: Fold
    n_trials: int
    champion_params: dict[str, Any]
    train_stats: PerformanceStats
    oos_stats: PerformanceStats
    robustness_score: float
    is_stable_plateau: bool
    oos_deals: list = field(repr=False, default_factory=list)
    oos_equity_curve: list = field(repr=False, default_factory=list)
    all_trials: list[RobustnessResult] = field(repr=False, default_factory=list)
    # -- production-scale / pruning stats --
    n_completed_trials: int = 0
    n_pruned_trials: int = 0
    best_raw_score: Optional[float] = None
    runtime_seconds: float = 0.0


@dataclass
class WalkForwardResult:
    folds: list[FoldResult]
    equity_curve: list[EquityPoint]              # chained, OOS-only walk-forward equity curve
    aggregate_oos_stats: Optional[PerformanceStats]
    aggregate_robustness: float
    holdout_stats: Optional[PerformanceStats] = None
    holdout_champion_params: Optional[dict[str, Any]] = None
    # -- production-scale / pruning stats --
    total_trials: int = 0
    total_completed_trials: int = 0
    total_pruned_trials: int = 0
    total_runtime_seconds: float = 0.0    # sum of per-fold optimization time (CPU-time-like)
    wall_clock_seconds: float = 0.0       # actual elapsed time for the whole run_walk_forward call
    best_score_overall: Optional[float] = None

    @property
    def pruned_pct(self) -> float:
        return (self.total_pruned_trials / self.total_trials * 100.0) if self.total_trials else 0.0


def _compute_fold(
    fold: Fold,
    strategy_cls: type[StrategyBase],
    spec: SymbolSpec,
    optimize_keys: list[str],
    n_trials: int,
    objective_config: ObjectiveConfig,
    run_config_template: RunConfig,
    window_loader: WindowLoader,
    fixed_params: Optional[dict[str, Any]],
    seed: int,
    robustness_bandwidth: float,
    pruning_config: Optional[PruningConfig],
    range_overrides: Optional[dict[str, RangeOverride]] = None,
) -> Optional[FoldResult]:
    """Computes ONE fold end-to-end: independent Optuna study on the
    fold's train window (optionally pruned), robustness-aware champion
    selection, OOS evaluation. Self-contained and independent of every
    other fold -- the unit of work for both sequential and
    ProcessPoolExecutor-parallel dispatch (see run_walk_forward).
    Module-level (not a nested closure) specifically so it is picklable
    for multiprocessing.
    """
    t_start = time.perf_counter()
    param_space = strategy_cls.param_space()

    train_data = window_loader(fold.warmup_start, fold.purged_train_end)
    if train_data is None:
        return None

    trial_records: list[TrialRecord] = []
    pruner = build_pruner(pruning_config)
    pruning_enabled = pruning_config is not None and pruning_config.enabled

    def _objective(trial: optuna.Trial) -> float:
        params = {**(fixed_params or {}), **suggest_params(trial, param_space, optimize_keys, range_overrides)}
        train_run_config = RunConfig(magic=run_config_template.magic,
                                      starting_balance=run_config_template.starting_balance,
                                      tie_break=run_config_template.tie_break,
                                      default_spread_points=run_config_template.default_spread_points)

        on_checkpoint = None
        checkpoint_interval = None
        if pruning_enabled:
            n_bars = train_data.step_count()
            checkpoint_interval = max(1, n_bars // pruning_config.n_checkpoints)

            def on_checkpoint(i: int, partial_result: BacktestResult) -> None:
                # Computed ENTIRELY from the training window already
                # loaded above -- the OOS window for this fold was
                # never fetched into this function at all, so pruning
                # cannot leak OOS information even in principle.
                filtered = _rebase_from(partial_result, fold.train_start)
                partial_stats = compute_stats(filtered, train_run_config.starting_balance)
                intermediate_score = weighted_score(partial_stats, objective_config)
                step = i // checkpoint_interval
                trial.report(intermediate_score, step)
                if trial.should_prune():
                    raise optuna.TrialPruned()

        _result, stats = _run_window(strategy_cls, params, train_data, spec, train_run_config,
                                      fold.train_start, on_checkpoint=on_checkpoint,
                                      checkpoint_interval=checkpoint_interval)
        score = weighted_score(stats, objective_config)
        trial_records.append(TrialRecord(trial.number, dict(params), stats, score))
        return score

    study = optuna.create_study(direction="maximize", pruner=pruner,
                                 sampler=optuna.samplers.TPESampler(seed=seed + fold.index))
    study.optimize(_objective, n_trials=n_trials, show_progress_bar=False)

    n_completed = sum(1 for t in study.trials if t.state == optuna.trial.TrialState.COMPLETE)
    n_pruned = sum(1 for t in study.trials if t.state == optuna.trial.TrialState.PRUNED)

    if not trial_records:
        return None   # every trial pruned or failed -- nothing to select a champion from; skip this fold

    robustness_results = compute_robustness(trial_records, param_space, optimize_keys,
                                             objective_config, bandwidth=robustness_bandwidth)
    champion = select_champion(robustness_results)
    champion_params = {**(fixed_params or {}), **champion.params}
    champion_train_stats = next(t.stats for t in trial_records if t.trial_number == champion.trial_number)
    best_raw_score = max(t.raw_score for t in trial_records)

    test_data = window_loader(fold.test_warmup_start, fold.test_end)
    if test_data is None:
        return None
    oos_run_config = RunConfig(magic=run_config_template.magic,
                                starting_balance=run_config_template.starting_balance,
                                tie_break=run_config_template.tie_break,
                                default_spread_points=run_config_template.default_spread_points)
    oos_result, oos_stats = _run_window(strategy_cls, champion_params, test_data, spec,
                                         oos_run_config, fold.embargoed_test_start)

    return FoldResult(
        fold=fold, n_trials=len(study.trials), champion_params=champion_params,
        train_stats=champion_train_stats, oos_stats=oos_stats,
        robustness_score=champion.robustness_score, is_stable_plateau=champion.is_stable_plateau,
        oos_deals=list(oos_result.deals), oos_equity_curve=list(oos_result.equity_curve),
        all_trials=robustness_results,
        n_completed_trials=n_completed, n_pruned_trials=n_pruned,
        best_raw_score=best_raw_score, runtime_seconds=time.perf_counter() - t_start,
    )


def chain_equity_curves(fold_results: list[FoldResult], starting_balance: float) -> list[EquityPoint]:
    """Reconstructs one continuous, compounding equity curve from each
    fold's INDEPENDENTLY-computed OOS equity curve (each nominally
    starting at `starting_balance`) by shifting every fold after the
    first by the running sum of prior folds' realized OOS net profit --
    purely additive, so it changes no trading decision and (for
    FIXED_LOTS/FIXED_DOLLARS sizing) reproduces exactly the numbers a
    sequential, running-balance-chained simulation would have produced.
    """
    chained: list[EquityPoint] = []
    offset = 0.0
    for fr in fold_results:
        for e in fr.oos_equity_curve:
            chained.append(EquityPoint(time=e.time, balance=e.balance + offset, equity=e.equity + offset))
        offset += fr.oos_stats.net_profit
    return chained


def run_walk_forward(
    strategy_cls: type[StrategyBase],
    spec: SymbolSpec,
    wf_config: WalkForwardConfig,
    optimize_keys: list[str],
    n_trials: int,
    objective_config: ObjectiveConfig,
    run_config_template: RunConfig,
    data_start,
    data_end,
    window_loader: WindowLoader,
    fixed_params: Optional[dict[str, Any]] = None,
    seed: int = 42,
    robustness_bandwidth: float = 0.15,
    pruning_config: Optional[PruningConfig] = None,
    max_workers: Optional[int] = None,
    on_fold_complete: Optional[Callable[[FoldResult], None]] = None,
    range_overrides: Optional[dict[str, RangeOverride]] = None,
) -> WalkForwardResult:
    """Runs the complete walk-forward pipeline. `window_loader(date_from,
    date_to) -> MultiTimeframeData | None` supplies data for every
    train/test window (see optimization/data_window.py's
    make_cache_window_loader for the production, cache-backed,
    picklable implementation needed for max_workers > 1).

    `max_workers`: None/1 (default) runs folds sequentially, in a plain
    loop -- byte-identical to the original Phase B implementation's
    control flow. An integer > 1 dispatches independent folds across a
    ProcessPoolExecutor; since folds share no state (see module
    docstring), this changes nothing about what gets computed, only how
    many of them run at once. Results are always reassembled in
    ascending fold-index order before further processing, so the
    output's fold ordering and the chained equity curve are identical
    regardless of completion order in the pool -- reproducibility is
    unaffected by parallelism.
    """
    wall_start = time.perf_counter()
    folds = generate_folds(wf_config, data_start, data_end)

    fold_args = [
        (fold, strategy_cls, spec, optimize_keys, n_trials, objective_config, run_config_template,
         window_loader, fixed_params, seed, robustness_bandwidth, pruning_config, range_overrides)
        for fold in folds
    ]

    fold_results: list[FoldResult] = []
    if max_workers and max_workers > 1:
        results_by_index: dict[int, FoldResult] = {}
        with ProcessPoolExecutor(max_workers=max_workers) as executor:
            futures = {executor.submit(_compute_fold, *args): args[0].index for args in fold_args}
            for future in as_completed(futures):
                fr = future.result()
                if fr is not None:
                    results_by_index[futures[future]] = fr
        for fold in folds:
            if fold.index in results_by_index:
                fr = results_by_index[fold.index]
                fold_results.append(fr)
                if on_fold_complete is not None:
                    on_fold_complete(fr)
    else:
        for args in fold_args:
            fr = _compute_fold(*args)
            if fr is not None:
                fold_results.append(fr)
                if on_fold_complete is not None:
                    on_fold_complete(fr)

    chained_equity = chain_equity_curves(fold_results, run_config_template.starting_balance)

    aggregate_oos_stats = None
    if chained_equity:
        aggregate_result = BacktestResult(
            deals=[d for fr in fold_results for d in fr.oos_deals],
            equity_curve=chained_equity, same_bar_conflicts=0,
        )
        aggregate_oos_stats = compute_stats(aggregate_result, run_config_template.starting_balance)

    aggregate_robustness = float(np.mean([fr.robustness_score for fr in fold_results])) if fold_results else 0.0
    total_oos_net_profit = sum(fr.oos_stats.net_profit for fr in fold_results)

    holdout_stats = None
    holdout_champion_params = None
    if wf_config.final_holdout is not None and fold_results:
        holdout_start = pd.Timestamp(data_end) - wf_config.final_holdout
        holdout_champion_params = fold_results[-1].champion_params
        holdout_warmup_start = max(pd.Timestamp(data_start), holdout_start - wf_config.warmup)
        holdout_data = window_loader(holdout_warmup_start, data_end)
        if holdout_data is not None:
            holdout_run_config = RunConfig(magic=run_config_template.magic,
                                            starting_balance=run_config_template.starting_balance + total_oos_net_profit,
                                            tie_break=run_config_template.tie_break,
                                            default_spread_points=run_config_template.default_spread_points)
            _holdout_result, holdout_stats = _run_window(strategy_cls, holdout_champion_params, holdout_data,
                                                           spec, holdout_run_config, holdout_start)

    total_trials = sum(fr.n_trials for fr in fold_results)
    total_completed = sum(fr.n_completed_trials for fr in fold_results)
    total_pruned = sum(fr.n_pruned_trials for fr in fold_results)
    best_scores = [fr.best_raw_score for fr in fold_results if fr.best_raw_score is not None]

    return WalkForwardResult(
        folds=fold_results, equity_curve=chained_equity, aggregate_oos_stats=aggregate_oos_stats,
        aggregate_robustness=aggregate_robustness, holdout_stats=holdout_stats,
        holdout_champion_params=holdout_champion_params,
        total_trials=total_trials, total_completed_trials=total_completed, total_pruned_trials=total_pruned,
        total_runtime_seconds=sum(fr.runtime_seconds for fr in fold_results),
        wall_clock_seconds=time.perf_counter() - wall_start,
        best_score_overall=max(best_scores) if best_scores else None,
    )
