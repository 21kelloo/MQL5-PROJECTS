"""Parameter stability / sensitivity analysis and robustness-aware
champion selection (Phase B). Given every completed Optuna trial from
one fold's study, identifies whether the best-performing region of
parameter space is a broad, STABLE PLATEAU (many nearby parameter
combinations also perform well -- evidence the good performance
reflects genuine signal) or a narrow, isolated PEAK (performance drops
sharply just off that exact point -- classic in-sample overfitting
fingerprint, unlikely to generalize out-of-sample).

Method: for each trial, compute a Gaussian-kernel-weighted average of
OTHER trials' scores, weighted by normalized distance in the
OPTIMIZED-parameter space (categorical/bool parameters must match
exactly to count as a neighbor at all -- a plateau claim across two
different categorical branches is not meaningful). A trial sitting on a
plateau has a neighborhood average close to its own raw score; a trial
sitting on an isolated spike has a neighborhood average far below it.
The champion is then selected using the SAME weighted objective formula
as the live search (optimization/objective.py), with the robustness
term now filled in from this neighborhood analysis -- so "rank by
robustness, not highest profit" is literal, not just a description.
"""
from __future__ import annotations

import math
from dataclasses import dataclass
from typing import Optional

from quant_research.core.performance import PerformanceStats
from quant_research.core.strategy_base import ParamSpec
from quant_research.optimization.objective import ObjectiveConfig, weighted_score

PLATEAU_RETENTION_RATIO = 0.7   # neighborhood_score must retain >= 70% of raw_score to count as a "stable plateau"
MIN_EFFECTIVE_NEIGHBORS = 2.0   # below this effective neighbor count, robustness is reported as unknown/neutral


@dataclass(frozen=True)
class TrialRecord:
    trial_number: int
    params: dict
    stats: PerformanceStats
    raw_score: float


@dataclass(frozen=True)
class RobustnessResult:
    trial_number: int
    params: dict
    raw_score: float
    neighborhood_score: float
    robustness_score: float          # [0, 1], min-max normalized neighborhood_score across the study
    effective_neighbor_count: float
    is_stable_plateau: bool
    combined_score: float            # champion-selection score: same weighted formula, robustness now real


def _normalized_distance(a: dict, b: dict, param_space: dict[str, ParamSpec],
                          keys: list[str]) -> Optional[float]:
    """Euclidean distance across numeric optimized params, each
    normalized by its declared [low, high] range so no single
    wide-range parameter dominates. Returns None (not a neighbor at
    all) if any categorical/bool optimized param differs.
    """
    sq = 0.0
    n = 0
    for k in keys:
        spec = param_space[k]
        if spec.kind in ("float", "int"):
            lo, hi = spec.low, spec.high
            span = (hi - lo) if (hi is not None and lo is not None and hi > lo) else 1.0
            d = (a[k] - b[k]) / span
            sq += d * d
            n += 1
        else:
            if a[k] != b[k]:
                return None
    return math.sqrt(sq) if n else 0.0


def compute_robustness(trials: list[TrialRecord], param_space: dict[str, ParamSpec],
                        optimize_keys: list[str], objective_config: ObjectiveConfig,
                        bandwidth: float = 0.15) -> list[RobustnessResult]:
    """One RobustnessResult per trial. `bandwidth` is the Gaussian
    kernel width in normalized-distance units (0.15 means parameter
    combinations within roughly 15% of each numeric range's span
    contribute most of the neighborhood weight).
    """
    if not trials:
        return []

    neighborhood_scores: list[float] = []
    effective_counts: list[float] = []
    for ti in trials:
        weights, values = [], []
        for tj in trials:
            if tj.trial_number == ti.trial_number:
                continue
            d = _normalized_distance(ti.params, tj.params, param_space, optimize_keys)
            if d is None:
                continue
            w = math.exp(-(d * d) / (2 * bandwidth * bandwidth))
            weights.append(w)
            values.append(tj.raw_score)
        eff_n = sum(weights)
        effective_counts.append(eff_n)
        neighborhood_scores.append((sum(w * v for w, v in zip(weights, values)) / eff_n) if eff_n > 0 else ti.raw_score)

    lo, hi = min(neighborhood_scores), max(neighborhood_scores)
    span = (hi - lo) if hi > lo else 1.0

    results = []
    for ti, nscore, eff_n in zip(trials, neighborhood_scores, effective_counts):
        robustness_score = (nscore - lo) / span
        is_plateau = (
            eff_n >= MIN_EFFECTIVE_NEIGHBORS
            and (nscore >= ti.raw_score * PLATEAU_RETENTION_RATIO if ti.raw_score > 0
                 else nscore >= ti.raw_score - abs(ti.raw_score) * (1 - PLATEAU_RETENTION_RATIO))
        )
        combined = weighted_score(ti.stats, objective_config, robustness_override=robustness_score)
        results.append(RobustnessResult(
            trial_number=ti.trial_number, params=ti.params, raw_score=ti.raw_score,
            neighborhood_score=nscore, robustness_score=robustness_score,
            effective_neighbor_count=eff_n, is_stable_plateau=is_plateau, combined_score=combined,
        ))
    return results


def select_champion(results: list[RobustnessResult]) -> RobustnessResult:
    """The fold's champion: highest COMBINED (robustness-reweighted)
    score, not highest raw_score -- this is the literal implementation
    of "rank by robustness, not highest profit."
    """
    if not results:
        raise ValueError("No trials to select a champion from")
    return max(results, key=lambda r: r.combined_score)
