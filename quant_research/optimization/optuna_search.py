"""Builds an Optuna search space directly from a strategy's
param_space() registry (core/strategy_base.py's ParamSpec) -- the same
single source of truth already used for .set export and sensitivity
sweeps, so a walk-forward run's optimizable ranges can never silently
drift from what param_space() declares.
"""
from __future__ import annotations

from dataclasses import dataclass
from typing import Any, Optional

from quant_research.core.strategy_base import ParamSpec


@dataclass(frozen=True)
class RangeOverride:
    """Per-RUN search-range override for one optimize_keys entry --
    does NOT touch the strategy's own param_space() declaration (its
    `low`/`high`/`step`/`choices` remain whatever the strategy file
    says, e.g. for .set export and every OTHER run); this only changes
    what a SPECIFIC optimization run searches. None fields fall back to
    the strategy's own declared value for that field.
    """
    low: Optional[float] = None
    high: Optional[float] = None
    step: Optional[float] = None
    choices: Optional[list] = None


def suggest_params(trial, param_space: dict[str, ParamSpec], optimize_keys: list[str],
                    range_overrides: Optional[dict[str, RangeOverride]] = None) -> dict[str, Any]:
    """Returns one trial's suggested values for every key in
    `optimize_keys`, using the [low, high, step]/choices declared on
    each key's ParamSpec, UNLESS `range_overrides` supplies a
    RangeOverride for that key (field-by-field: only the overridden
    fields change, everything else still comes from param_space()).
    Any key present in optimize_keys but missing low/high (for numeric
    kinds) or choices (for categorical), after overrides are applied,
    is a configuration error -- raised immediately rather than silently
    falling back to a default, since an un-searchable "optimizable"
    parameter is always a mistake, not a valid state.
    """
    range_overrides = range_overrides or {}
    params: dict[str, Any] = {}
    for key in optimize_keys:
        if key not in param_space:
            raise KeyError(f"optimize_keys references unknown parameter {key!r}; "
                            f"known: {sorted(param_space)}")
        spec = param_space[key]
        override = range_overrides.get(key)
        low = override.low if (override and override.low is not None) else spec.low
        high = override.high if (override and override.high is not None) else spec.high
        step = override.step if (override and override.step is not None) else spec.step
        choices = override.choices if (override and override.choices is not None) else spec.choices

        if spec.kind == "int":
            if low is None or high is None:
                raise ValueError(f"{key!r} (kind=int) has no low/high range in param_space() or range_overrides")
            params[key] = trial.suggest_int(key, int(low), int(high), step=int(step) if step else 1)
        elif spec.kind == "float":
            if low is None or high is None:
                raise ValueError(f"{key!r} (kind=float) has no low/high range in param_space() or range_overrides")
            params[key] = trial.suggest_float(key, float(low), float(high), step=step)
        elif spec.kind == "bool":
            params[key] = trial.suggest_categorical(key, [True, False])
        elif spec.kind == "categorical":
            params[key] = trial.suggest_categorical(key, choices if choices is not None else [spec.default])
        else:
            raise ValueError(f"Unsupported ParamSpec.kind={spec.kind!r} for {key!r}")
    return params
