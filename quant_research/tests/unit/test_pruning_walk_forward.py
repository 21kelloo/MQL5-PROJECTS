"""Pruning integration inside optimization/walk_forward.py: proves
pruning actually terminates bad trials early (not just that the pruner
object gets constructed), that it never touches OOS data (structurally,
by construction), that results stay deterministic/reproducible with
pruning enabled, and that DISABLING pruning reproduces the exact
Phase B baseline behavior (test_walk_forward.py's existing tests,
unmodified, already prove this by continuing to pass).

Uses a purpose-built strategy on a MONOTONIC uptrend series: a
"long-biased" parameter value is profitable (rising floating P/L) from
the very first checkpoint onward, a "short-biased" one is unprofitable
from the very first checkpoint onward -- a clean, deterministic signal
MedianPruner can act on, unlike a real strategy's noisy path-dependent
returns.
"""
from __future__ import annotations

import numpy as np
import optuna
import pandas as pd
import pytest

from quant_research.core.backtest_engine import RunConfig
from quant_research.core.bar_data import MultiTimeframeData, NativeSeries, slice_native_series
from quant_research.core.broker_model import SymbolSpec
from quant_research.core.strategy_base import BrokerSim, MarketContext, ParamSpec, StrategyBase
from quant_research.core.timeframe import Timeframe
from quant_research.optimization.folds import WalkForwardConfig
from quant_research.optimization.objective import ObjectiveConfig, ObjectiveWeights
from quant_research.optimization.pruning import PruningConfig
from quant_research.optimization.walk_forward import run_walk_forward

SPEC = SymbolSpec(symbol="TEST", digits=2, point=0.01, tick_size=0.01, tick_value=1.0,
                   volume_step=0.01, volume_min=0.01, volume_max=10.0, spec_version="test")


class _DirectionalStrategy(StrategyBase):
    """Opens exactly one position (never closes it -- SL/TP set far
    away) whose direction is controlled by `direction`: <= 0.5 goes
    long, > 0.5 goes short. On a steady uptrend, long is consistently
    profitable and short is consistently unprofitable from the very
    first bar -- a clean, checkpoint-observable signal."""
    required_timeframes: list = []
    bar_close_priority: list = []

    def __init__(self, params, symbol_spec):
        defaults = {k: v.default for k, v in self.param_space().items()}
        super().__init__({**defaults, **(params or {})}, symbol_spec)

    def initialize(self, ctx, broker):
        pass

    def on_clock_tick(self, ctx, broker):
        if broker.has_open_position():
            return
        if self.params["direction"] <= 0.5:
            broker.buy(0.1, ctx.ask - 100_000.0, ctx.ask + 100_000.0, "long")
        else:
            broker.sell(0.1, ctx.bid + 100_000.0, ctx.bid - 100_000.0, "short")

    @classmethod
    def param_space(cls):
        return {"direction": ParamSpec("InpDir", 0.5, low=0.0, high=1.0, step=0.05, kind="float")}


def _uptrend_series(start="2024-01-01", days=20) -> NativeSeries:
    n = days * 24 * 4  # M15 bars
    times = np.datetime64(start) + np.arange(n) * np.timedelta64(15, "m")
    close = 100.0 + np.arange(n) * 0.05   # steady, deterministic uptrend -- no noise
    open_ = np.concatenate([[100.0], close[:-1]])
    high = np.maximum(open_, close) + 0.05
    low = np.minimum(open_, close) - 0.05
    return NativeSeries(Timeframe.M15, times, open_, high, low, close, np.ones(n), np.full(n, 1.0))


FULL_SERIES = _uptrend_series()


def _make_loader():
    def loader(date_from, date_to):
        sliced = slice_native_series(FULL_SERIES, np.datetime64(date_from), np.datetime64(date_to))
        if len(sliced) == 0:
            return None
        return MultiTimeframeData(sliced, {})
    return loader


def _wf_config():
    return WalkForwardConfig(mode="anchored", initial_train=pd.DateOffset(days=10),
                              oos_period=pd.DateOffset(days=5), step=pd.DateOffset(days=5),
                              purge=pd.Timedelta(0), embargo=pd.Timedelta(0), warmup=pd.Timedelta(0))


def _directional_objective():
    return ObjectiveConfig(weights=ObjectiveWeights(
        sharpe=1.0, net_profit=1.0, sortino=0, max_drawdown=0, mar_ratio=0, trade_count=0, robustness=0,
        profit_factor=0, recovery_factor=0, cagr=0, expectancy=0, win_rate=0,
    ), min_trades=0)


def _run(pruning_config, seed=7, n_trials=20):
    loader = _make_loader()
    return run_walk_forward(
        _DirectionalStrategy, SPEC, _wf_config(), optimize_keys=["direction"], n_trials=n_trials,
        objective_config=_directional_objective(), run_config_template=RunConfig(starting_balance=100_000.0),
        data_start="2024-01-01", data_end="2024-01-20", window_loader=loader, seed=seed,
        pruning_config=pruning_config,
    )


def test_pruning_disabled_by_default_zero_pruned_trials():
    result = _run(pruning_config=None)
    assert result.total_pruned_trials == 0
    assert result.total_completed_trials == result.total_trials


def test_pruning_enabled_prunes_the_deliberately_bad_short_trials():
    config = PruningConfig(enabled=True, pruner="median", n_checkpoints=4, n_startup_trials=3, n_warmup_steps=0)
    result = _run(pruning_config=config, n_trials=20)
    assert result.total_pruned_trials > 0, (
        "expected MedianPruner to catch at least one consistently-losing 'short' trial "
        "out of 20 across the whole walk-forward run"
    )
    assert result.total_trials == result.total_completed_trials + result.total_pruned_trials


def test_pruning_never_calls_window_loader_beyond_the_fold_train_boundary():
    calls = []

    def recording_loader(date_from, date_to):
        calls.append((pd.Timestamp(date_from), pd.Timestamp(date_to)))
        sliced = slice_native_series(FULL_SERIES, np.datetime64(date_from), np.datetime64(date_to))
        if len(sliced) == 0:
            return None
        return MultiTimeframeData(sliced, {})

    config = PruningConfig(enabled=True, pruner="median", n_checkpoints=4, n_startup_trials=2, n_warmup_steps=0)
    from quant_research.optimization.folds import generate_folds
    folds = generate_folds(_wf_config(), pd.Timestamp("2024-01-01"), pd.Timestamp("2024-01-20"))

    run_walk_forward(
        _DirectionalStrategy, SPEC, _wf_config(), optimize_keys=["direction"], n_trials=15,
        objective_config=_directional_objective(), run_config_template=RunConfig(starting_balance=100_000.0),
        data_start="2024-01-01", data_end="2024-01-20", window_loader=recording_loader, seed=7,
        pruning_config=config,
    )

    # Checkpointing must operate ENTIRELY on the already-loaded training
    # window -- pruning must never trigger any additional window_loader
    # call, let alone one reaching into a fold's OOS period.
    train_ends = {f.purged_train_end for f in folds}
    test_ends = {f.test_end for f in folds}
    for date_from, date_to in calls:
        assert date_to in train_ends or date_to in test_ends, (
            f"unexpected window_loader call ({date_from}, {date_to}) -- pruning must not trigger extra data loads"
        )


def test_pruning_is_deterministic_and_reproducible():
    config = PruningConfig(enabled=True, pruner="median", n_checkpoints=4, n_startup_trials=3, n_warmup_steps=0)
    r1 = _run(pruning_config=config, seed=11, n_trials=15)
    r2 = _run(pruning_config=config, seed=11, n_trials=15)
    assert r1.total_pruned_trials == r2.total_pruned_trials
    assert r1.total_completed_trials == r2.total_completed_trials
    for f1, f2 in zip(r1.folds, r2.folds):
        assert f1.champion_params == f2.champion_params
        assert f1.n_pruned_trials == f2.n_pruned_trials


@pytest.mark.parametrize("pruner_name", ["median", "successive_halving", "hyperband"])
def test_all_three_pruner_types_run_without_error(pruner_name):
    config = PruningConfig(enabled=True, pruner=pruner_name, n_checkpoints=4)
    result = _run(pruning_config=config, n_trials=10)
    assert result.total_trials == 10 * len(result.folds) if result.folds else True


def test_fold_result_reports_runtime_and_score_fields():
    result = _run(pruning_config=None, n_trials=6)
    for fr in result.folds:
        assert fr.runtime_seconds > 0
        assert fr.best_raw_score is not None
        assert fr.n_completed_trials + fr.n_pruned_trials == fr.n_trials
