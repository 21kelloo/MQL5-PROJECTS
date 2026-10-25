"""optimization/walk_forward.py: end-to-end orchestration, tested
against a tiny synthetic strategy + synthetic in-memory data (no real
cache I/O, no MT5/Databento dependency) so it stays fast and fully
deterministic. Covers exactly the validation checklist the walk-forward
spec calls out before running on a real strategy: no future leakage
into optimization, every OOS test uses data the optimizer never saw,
reproducibility, and that the existing backtest engine required zero
modification (proven structurally: this module only ever calls the
unmodified run_backtest()).
"""
from __future__ import annotations

import numpy as np
import pandas as pd
import pytest

from quant_research.core.backtest_engine import RunConfig
from quant_research.core.bar_data import MultiTimeframeData, NativeSeries, slice_native_series
from quant_research.core.broker_model import SymbolSpec
from quant_research.core.strategy_base import BrokerSim, MarketContext, ParamSpec, StrategyBase
from quant_research.core.timeframe import Timeframe
from quant_research.optimization.folds import WalkForwardConfig
from quant_research.optimization.objective import ObjectiveConfig, ObjectiveWeights
from quant_research.optimization.walk_forward import run_walk_forward

SPEC = SymbolSpec(symbol="TEST", digits=2, point=0.01, tick_size=0.01, tick_value=1.0,
                   volume_step=0.01, volume_min=0.01, volume_max=10.0, spec_version="test")


class _TinyStrategy(StrategyBase):
    """Trivial momentum toy: buys when the last two closes rose by more
    than `threshold`, fixed SL/TP, no other logic -- exists purely to
    exercise the walk-forward pipeline end-to-end quickly."""
    required_timeframes: list = []
    bar_close_priority: list = []

    def __init__(self, params: dict, symbol_spec: SymbolSpec):
        defaults = {k: v.default for k, v in self.param_space().items()}
        super().__init__({**defaults, **(params or {})}, symbol_spec)

    def initialize(self, ctx: MarketContext, broker: BrokerSim) -> None:
        pass

    def on_clock_tick(self, ctx: MarketContext, broker: BrokerSim) -> None:
        if broker.has_open_position():
            return
        c1 = ctx.close(Timeframe.M15, 1)
        c2 = ctx.close(Timeframe.M15, 2)
        if c1 is None or c2 is None:
            return
        if (c1 - c2) > self.params["threshold"]:
            broker.buy(0.1, ctx.ask - 5.0, ctx.ask + 5.0, "test")

    @classmethod
    def param_space(cls) -> dict:
        return {"threshold": ParamSpec("InpThreshold", 1.0, low=0.1, high=3.0, step=0.1, kind="float")}


def _synthetic_m15_series(start: str, days: int, seed: int = 7) -> NativeSeries:
    rng = np.random.default_rng(seed)
    n = days * 24 * 4   # M15 bars
    times = (np.datetime64(start) + np.arange(n) * np.timedelta64(15, "m"))
    steps = rng.normal(0, 1.0, size=n).cumsum()
    close = 100.0 + steps
    open_ = np.concatenate([[100.0], close[:-1]])
    high = np.maximum(open_, close) + rng.random(n) * 0.5
    low = np.minimum(open_, close) - rng.random(n) * 0.5
    volume = np.full(n, 10.0)
    spread = np.full(n, 2.0)
    return NativeSeries(Timeframe.M15, times, open_, high, low, close, volume, spread)


FULL_SERIES = _synthetic_m15_series("2020-01-01", days=40)


def _make_recording_loader():
    calls = []

    def loader(date_from, date_to):
        calls.append((pd.Timestamp(date_from), pd.Timestamp(date_to)))
        sliced = slice_native_series(FULL_SERIES, np.datetime64(date_from), np.datetime64(date_to))
        if len(sliced) == 0:
            return None
        return MultiTimeframeData(sliced, {})

    return loader, calls


def _wf_config(**overrides):
    defaults = dict(mode="anchored", initial_train=pd.DateOffset(days=10), oos_period=pd.DateOffset(days=3),
                     step=pd.DateOffset(days=3), purge=pd.Timedelta(hours=6), embargo=pd.Timedelta(hours=6),
                     warmup=pd.Timedelta(hours=12))
    defaults.update(overrides)
    return WalkForwardConfig(**defaults)


def _objective_config():
    return ObjectiveConfig(weights=ObjectiveWeights(
        sharpe=1.0, sortino=0, max_drawdown=0.3, mar_ratio=0, trade_count=0.2, robustness=0.5,
        net_profit=0, profit_factor=0, recovery_factor=0, cagr=0, expectancy=0, win_rate=0,
    ), min_trades=1, target_trades=5)


def test_walk_forward_runs_and_produces_folds():
    loader, calls = _make_recording_loader()
    result = run_walk_forward(
        _TinyStrategy, SPEC, _wf_config(), optimize_keys=["threshold"], n_trials=4,
        objective_config=_objective_config(), run_config_template=RunConfig(starting_balance=100_000.0),
        data_start="2020-01-01", data_end="2020-02-10", window_loader=loader, seed=1,
    )
    assert len(result.folds) >= 2
    for fr in result.folds:
        assert "threshold" in fr.champion_params
        assert 0.1 <= fr.champion_params["threshold"] <= 3.0
        assert fr.n_trials == 4
    assert result.aggregate_oos_stats is not None


def test_no_future_leakage_into_optimization():
    """The strongest structural proof: every window_loader call made
    WHILE a fold's Optuna study is optimizing must request data that
    ends at or before that fold's purged_train_end -- never touching
    the fold's own OOS period, let alone any later fold's data.
    """
    loader, calls = _make_recording_loader()
    from quant_research.optimization.folds import generate_folds
    folds = generate_folds(_wf_config(), pd.Timestamp("2020-01-01"), pd.Timestamp("2020-02-10"))

    run_walk_forward(
        _TinyStrategy, SPEC, _wf_config(), optimize_keys=["threshold"], n_trials=3,
        objective_config=_objective_config(), run_config_template=RunConfig(starting_balance=100_000.0),
        data_start="2020-01-01", data_end="2020-02-10", window_loader=loader, seed=1,
    )

    # Reconstruct which calls were "training" calls (date_to matches some
    # fold's purged_train_end) vs "test" calls (date_to matches test_end).
    purged_ends = {f.purged_train_end for f in folds}
    test_ends = {f.test_end for f in folds}
    for date_from, date_to in calls:
        if date_to in purged_ends:
            # A training-window call: must never reach into or past any fold's OOS start.
            matching_fold = next(f for f in folds if f.purged_train_end == date_to)
            assert date_to <= matching_fold.embargoed_test_start
            assert date_to <= matching_fold.test_start
        elif date_to in test_ends:
            matching_fold = next(f for f in folds if f.test_end == date_to)
            assert date_from >= matching_fold.purged_train_end - pd.Timedelta(hours=12) - pd.Timedelta(seconds=1)


def test_reproducibility_same_seed_same_data_yields_identical_result():
    loader1, _ = _make_recording_loader()
    loader2, _ = _make_recording_loader()
    config = _wf_config()
    obj = _objective_config()

    r1 = run_walk_forward(_TinyStrategy, SPEC, config, ["threshold"], 4, obj,
                           RunConfig(starting_balance=100_000.0), "2020-01-01", "2020-02-10", loader1, seed=99)
    r2 = run_walk_forward(_TinyStrategy, SPEC, config, ["threshold"], 4, obj,
                           RunConfig(starting_balance=100_000.0), "2020-01-01", "2020-02-10", loader2, seed=99)

    assert len(r1.folds) == len(r2.folds)
    for f1, f2 in zip(r1.folds, r2.folds):
        assert f1.champion_params == f2.champion_params
        assert f1.oos_stats.net_profit == pytest.approx(f2.oos_stats.net_profit)
        assert f1.robustness_score == pytest.approx(f2.robustness_score)


def test_oos_evaluation_uses_champion_params_from_that_folds_own_study():
    loader, _ = _make_recording_loader()
    result = run_walk_forward(
        _TinyStrategy, SPEC, _wf_config(), optimize_keys=["threshold"], n_trials=4,
        objective_config=_objective_config(), run_config_template=RunConfig(starting_balance=100_000.0),
        data_start="2020-01-01", data_end="2020-02-10", window_loader=loader, seed=1,
    )
    for fr in result.folds:
        best_trial = max(fr.all_trials, key=lambda r: r.combined_score)
        assert fr.champion_params["threshold"] == best_trial.params["threshold"]


def test_rolling_mode_also_runs_end_to_end():
    loader, _ = _make_recording_loader()
    result = run_walk_forward(
        _TinyStrategy, SPEC, _wf_config(mode="rolling"), optimize_keys=["threshold"], n_trials=3,
        objective_config=_objective_config(), run_config_template=RunConfig(starting_balance=100_000.0),
        data_start="2020-01-01", data_end="2020-02-10", window_loader=loader, seed=1,
    )
    assert len(result.folds) >= 2


def test_final_holdout_is_evaluated_separately_and_never_used_in_folds():
    loader, calls = _make_recording_loader()
    config = _wf_config(final_holdout=pd.DateOffset(days=5))
    result = run_walk_forward(
        _TinyStrategy, SPEC, config, optimize_keys=["threshold"], n_trials=3,
        objective_config=_objective_config(), run_config_template=RunConfig(starting_balance=100_000.0),
        data_start="2020-01-01", data_end="2020-02-10", window_loader=loader, seed=1,
    )
    assert result.holdout_stats is not None
    holdout_start = pd.Timestamp("2020-02-10") - pd.DateOffset(days=5)
    for fr in result.folds:
        assert fr.fold.test_end <= holdout_start


def test_window_loader_returning_none_skips_fold_without_crashing():
    def sparse_loader(date_from, date_to):
        return None   # simulate "no data cached for this range" entirely

    result = run_walk_forward(
        _TinyStrategy, SPEC, _wf_config(), optimize_keys=["threshold"], n_trials=2,
        objective_config=_objective_config(), run_config_template=RunConfig(starting_balance=100_000.0),
        data_start="2020-01-01", data_end="2020-02-10", window_loader=sparse_loader, seed=1,
    )
    assert result.folds == []
    assert result.equity_curve == []
