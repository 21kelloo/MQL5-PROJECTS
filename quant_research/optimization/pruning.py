"""Optuna pruning configuration for the walk-forward optimizer.
Disabled by default (`PruningConfig().enabled is False`) -- when
disabled, walk_forward.py's study is created with `pruner=None`
(Optuna's own no-op default), leaving every existing result byte-for-
byte identical to before pruning support existed.

Pruning decisions are made from `trial.report(intermediate_score, step)`
calls fired by optimization/walk_forward.py's checkpoint callback, which
computes each intermediate score from a PREFIX of the SAME training
window already loaded for that fold (see core/backtest_engine.py's
on_checkpoint hook) -- the out-of-sample window for that fold is never
loaded into that code path at all, so "pruning must never use OOS
information" holds structurally, not just by convention.
"""
from __future__ import annotations

from dataclasses import dataclass
from typing import Optional

import optuna

_PRUNERS = ("median", "successive_halving", "hyperband", "none")


@dataclass(frozen=True)
class PruningConfig:
    enabled: bool = False
    pruner: str = "median"          # "median" | "successive_halving" | "hyperband" | "none"
    n_checkpoints: int = 4          # intermediate report points per trial, evenly spaced across the training window
    n_startup_trials: int = 5       # MedianPruner: no pruning until this many trials have COMPLETED
    n_warmup_steps: int = 1         # MedianPruner: no pruning before this many checkpoints within a trial
    min_resource: int = 1           # SuccessiveHalvingPruner / HyperbandPruner
    reduction_factor: int = 3       # SuccessiveHalvingPruner / HyperbandPruner

    def __post_init__(self):
        if self.pruner not in _PRUNERS:
            raise ValueError(f"pruner must be one of {_PRUNERS}, got {self.pruner!r}")
        if self.n_checkpoints < 1:
            raise ValueError("n_checkpoints must be >= 1")


def build_pruner(config: Optional[PruningConfig]) -> Optional[optuna.pruners.BasePruner]:
    """None (Optuna's no-op) when pruning is disabled or config is None
    -- the caller always passes this straight to
    optuna.create_study(pruner=...), so "disabled" and "not configured"
    behave identically."""
    if config is None or not config.enabled or config.pruner == "none":
        return None
    if config.pruner == "median":
        return optuna.pruners.MedianPruner(n_startup_trials=config.n_startup_trials,
                                            n_warmup_steps=config.n_warmup_steps)
    if config.pruner == "successive_halving":
        return optuna.pruners.SuccessiveHalvingPruner(min_resource=config.min_resource,
                                                        reduction_factor=config.reduction_factor)
    if config.pruner == "hyperband":
        return optuna.pruners.HyperbandPruner(min_resource=config.min_resource,
                                               max_resource=config.n_checkpoints,
                                               reduction_factor=config.reduction_factor)
    raise ValueError(f"Unknown pruner: {config.pruner!r}")   # unreachable given __post_init__, kept for clarity
