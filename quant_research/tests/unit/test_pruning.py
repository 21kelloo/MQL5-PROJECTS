"""optimization/pruning.py: PruningConfig validation and build_pruner
for each supported algorithm, plus the disabled/None-is-a-no-op
contract walk_forward.py relies on to keep pruning fully opt-in.
"""
import optuna
import pytest

from quant_research.optimization.pruning import PruningConfig, build_pruner


def test_disabled_config_returns_none():
    assert build_pruner(PruningConfig(enabled=False)) is None


def test_none_config_returns_none():
    assert build_pruner(None) is None


def test_pruner_none_string_returns_none_even_if_enabled():
    assert build_pruner(PruningConfig(enabled=True, pruner="none")) is None


def test_median_pruner_built_with_configured_params():
    p = build_pruner(PruningConfig(enabled=True, pruner="median", n_startup_trials=7, n_warmup_steps=2))
    assert isinstance(p, optuna.pruners.MedianPruner)


def test_successive_halving_pruner_built():
    p = build_pruner(PruningConfig(enabled=True, pruner="successive_halving", min_resource=2, reduction_factor=4))
    assert isinstance(p, optuna.pruners.SuccessiveHalvingPruner)


def test_hyperband_pruner_built():
    p = build_pruner(PruningConfig(enabled=True, pruner="hyperband", n_checkpoints=6))
    assert isinstance(p, optuna.pruners.HyperbandPruner)


def test_invalid_pruner_name_rejected_at_construction():
    with pytest.raises(ValueError):
        PruningConfig(pruner="not_a_real_pruner")


def test_invalid_n_checkpoints_rejected():
    with pytest.raises(ValueError):
        PruningConfig(n_checkpoints=0)
