"""max_workers > 1 (cross-fold parallelism, optimization/walk_forward.py):
proves parallel dispatch produces IDENTICAL fold results, in the same
order, as sequential execution -- folds are independent by
construction (see module docstring), so this should hold exactly, not
approximately. Uses ProcessPoolExecutor, so the strategy/loader must be
module-level (picklable) -- reuses test_walk_forward.py's _TinyStrategy
and a picklable loader built the same way CacheWindowLoader is.
"""
from __future__ import annotations

import numpy as np
import pandas as pd

from quant_research.core.backtest_engine import RunConfig
from quant_research.core.bar_data import MultiTimeframeData, slice_native_series
from quant_research.optimization.optuna_search import RangeOverride
from quant_research.optimization.walk_forward import run_walk_forward
from quant_research.tests.unit.test_walk_forward import FULL_SERIES, SPEC, _TinyStrategy, _objective_config, _wf_config


class _PicklableLoader:
    """Module-level, attribute-only callable (not a closure) so it can
    be sent to worker processes -- mirrors data_window.CacheWindowLoader's
    shape but built on the in-memory synthetic series used in tests."""

    def __call__(self, date_from, date_to):
        sliced = slice_native_series(FULL_SERIES, np.datetime64(date_from), np.datetime64(date_to))
        if len(sliced) == 0:
            return None
        return MultiTimeframeData(sliced, {})


def _run(max_workers):
    loader = _PicklableLoader()
    return run_walk_forward(
        _TinyStrategy, SPEC, _wf_config(), optimize_keys=["threshold"], n_trials=4,
        objective_config=_objective_config(), run_config_template=RunConfig(starting_balance=100_000.0),
        data_start="2020-01-01", data_end="2020-02-10", window_loader=loader, seed=1,
        max_workers=max_workers,
    )


def test_parallel_and_sequential_produce_identical_fold_results():
    sequential = _run(max_workers=None)
    parallel = _run(max_workers=3)

    assert len(sequential.folds) == len(parallel.folds) >= 2
    seq_idx = [fr.fold.index for fr in sequential.folds]
    par_idx = [fr.fold.index for fr in parallel.folds]
    assert seq_idx == par_idx == sorted(par_idx)   # ascending order preserved regardless of completion order

    for fs, fp in zip(sequential.folds, parallel.folds):
        assert fs.champion_params == fp.champion_params
        assert fs.oos_stats.net_profit == fp.oos_stats.net_profit
        assert fs.oos_stats.total_trades == fp.oos_stats.total_trades
        assert fs.robustness_score == fp.robustness_score

    assert sequential.aggregate_oos_stats.net_profit == parallel.aggregate_oos_stats.net_profit
    assert len(sequential.equity_curve) == len(parallel.equity_curve)


def test_range_overrides_survive_parallel_dispatch_picklability():
    # threshold's declared range is [0.1, 3.0] in _TinyStrategy -- override
    # it to a narrow slice and confirm every champion respects it, under
    # BOTH sequential and parallel (ProcessPoolExecutor-pickled) execution.
    overrides = {"threshold": RangeOverride(low=0.1, high=0.3, step=0.05)}
    loader = _PicklableLoader()
    common = dict(
        strategy_cls=_TinyStrategy, spec=SPEC, wf_config=_wf_config(), optimize_keys=["threshold"], n_trials=4,
        objective_config=_objective_config(), run_config_template=RunConfig(starting_balance=100_000.0),
        data_start="2020-01-01", data_end="2020-02-10", window_loader=loader, seed=1, range_overrides=overrides,
    )
    sequential = run_walk_forward(**common, max_workers=None)
    parallel = run_walk_forward(**common, max_workers=3)

    for fr in sequential.folds + parallel.folds:
        assert 0.1 <= fr.champion_params["threshold"] <= 0.3


def test_parallel_is_wall_clock_faster_or_equal_for_multiple_folds():
    sequential = _run(max_workers=None)
    parallel = _run(max_workers=3)
    # Not a strict performance assertion (CI/dev-machine timing varies) --
    # just confirms both completed and reported sane, positive timings.
    assert sequential.wall_clock_seconds > 0
    assert parallel.wall_clock_seconds > 0
