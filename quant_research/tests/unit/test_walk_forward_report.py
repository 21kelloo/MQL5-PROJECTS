"""reporting/walk_forward_report.py: the comprehensive report bundle
(fold table, aggregate stats, equity/drawdown plot, parameter
evolution) built from a real (tiny, synthetic) WalkForwardResult --
reuses the same fixtures as test_walk_forward.py rather than
duplicating the synthetic strategy/data setup.
"""
import json

from quant_research.core.backtest_engine import RunConfig
from quant_research.optimization.pruning import PruningConfig
from quant_research.optimization.walk_forward import run_walk_forward
from quant_research.reporting.walk_forward_report import fold_table, generate_report
from quant_research.tests.unit.test_walk_forward import (
    SPEC, _TinyStrategy, _make_recording_loader, _objective_config, _wf_config,
)


def _small_result():
    loader, _ = _make_recording_loader()
    return run_walk_forward(
        _TinyStrategy, SPEC, _wf_config(), optimize_keys=["threshold"], n_trials=3,
        objective_config=_objective_config(), run_config_template=RunConfig(starting_balance=100_000.0),
        data_start="2020-01-01", data_end="2020-02-10", window_loader=loader, seed=1,
    )


def test_fold_table_has_one_row_per_fold_with_expected_keys():
    result = _small_result()
    rows = fold_table(result)
    assert len(rows) == len(result.folds)
    for row in rows:
        assert "champion_params" in row and "oos_sharpe" in row and "robustness_score" in row


def test_generate_report_writes_all_artifacts(tmp_path):
    result = _small_result()
    paths = generate_report(result, tmp_path, "smoke_test", experiment_meta={"symbol": "TEST"})

    assert paths["json"].exists()
    manifest = json.loads(paths["json"].read_text(encoding="utf-8"))
    assert manifest["symbol"] == "TEST"
    assert manifest["n_folds"] == len(result.folds)
    assert len(manifest["folds"]) == len(result.folds)
    assert manifest["total_trials"] == result.total_trials
    assert manifest["total_completed_trials"] == result.total_completed_trials
    assert manifest["total_pruned_trials"] == result.total_pruned_trials
    assert manifest["wall_clock_seconds"] > 0
    for fold_row in manifest["folds"]:
        assert "n_completed_trials" in fold_row and "runtime_seconds" in fold_row and "best_raw_score" in fold_row

    assert paths["fold_csv"].exists()
    csv_text = paths["fold_csv"].read_text(encoding="utf-8")
    assert "param.threshold" in csv_text.splitlines()[0]

    assert paths["equity_plot"].exists()
    assert paths["equity_plot"].stat().st_size > 0

    assert paths["param_evolution_plot"].exists()
    assert paths["param_evolution_plot"].stat().st_size > 0

    for key in ("fold_metrics_plot", "train_vs_oos_plot", "robustness_plot"):
        assert paths[key].exists()
        assert paths[key].stat().st_size > 0


def test_generate_report_includes_pruning_plot_when_pruning_enabled(tmp_path):
    loader, _ = _make_recording_loader()
    result = run_walk_forward(
        _TinyStrategy, SPEC, _wf_config(), optimize_keys=["threshold"], n_trials=8,
        objective_config=_objective_config(), run_config_template=RunConfig(starting_balance=100_000.0),
        data_start="2020-01-01", data_end="2020-02-10", window_loader=loader, seed=1,
        pruning_config=PruningConfig(enabled=True, pruner="median", n_checkpoints=3, n_startup_trials=2),
    )
    paths = generate_report(result, tmp_path, "pruned_test")
    assert paths["pruning_plot"].exists()
    assert paths["pruning_plot"].stat().st_size > 0
    manifest = json.loads(paths["json"].read_text(encoding="utf-8"))
    assert manifest["total_trials"] == sum(f["n_optuna_trials"] for f in manifest["folds"])


def test_generate_report_handles_zero_folds_gracefully(tmp_path):
    from quant_research.optimization.walk_forward import WalkForwardResult
    empty = WalkForwardResult(folds=[], equity_curve=[], aggregate_oos_stats=None, aggregate_robustness=0.0)
    paths = generate_report(empty, tmp_path, "empty_test")
    assert paths["json"].exists()
    assert "equity_plot" not in paths
