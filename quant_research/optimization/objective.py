"""Configurable, multi-metric weighted optimization objective (Phase B).
Deliberately NOT "maximize net profit" by default -- the spec's own
framing is "the objective is NOT to maximize profit ... identify robust
parameter sets that generalize well." Every metric the spec lists
(Net Profit, Profit Factor, Sharpe, Sortino, Recovery Factor, Max
Drawdown, CAGR, MAR Ratio, Expectancy, Win Rate, Trade Count,
Robustness) is a separately configurable weight; metrics on very
different natural scales (dollars vs ratios vs percentages) are
normalized to comparable, roughly O(1) terms before weighting so no
single metric silently dominates just because of its units.

`robustness` is deliberately EXCLUDED from the live per-trial score
Optuna optimizes against (see weighted_score(..., robustness_override)):
a meaningful neighborhood-robustness estimate needs a real population of
nearby trials, which barely exists early in a study, so folding it into
the objective Optuna itself searches against would make much of the
search chase a sparse, still-stabilizing quantity. Instead, robustness
is computed once, post-study, over ALL completed trials
(optimization/robustness.py) and folded back into this SAME weighted
formula only when selecting the fold's final champion -- a two-stage
design (search freely, then re-rank by robustness) that matches
standard walk-forward practice and this project's own original
methodology notes (search on a per-trial metric, promote a champion
using a separate post-study robustness/stability gate).
"""
from __future__ import annotations

from dataclasses import dataclass, field
from typing import Optional

from quant_research.core.performance import PerformanceStats

_CLIP = 10.0


@dataclass(frozen=True)
class ObjectiveWeights:
    net_profit: float = 0.0
    profit_factor: float = 0.0
    sharpe: float = 1.0
    sortino: float = 0.5
    recovery_factor: float = 0.0
    max_drawdown: float = 0.5     # penalty weight -- always contributes <= 0
    cagr: float = 0.0
    mar_ratio: float = 0.5
    expectancy: float = 0.0
    win_rate: float = 0.0
    trade_count: float = 0.2
    robustness: float = 0.5

    def total(self) -> float:
        return sum(getattr(self, k) for k in self.__dataclass_fields__)


@dataclass(frozen=True)
class ObjectiveConfig:
    weights: ObjectiveWeights = field(default_factory=ObjectiveWeights)
    starting_balance: float = 100_000.0
    min_trades: int = 5       # below this, trade_count term turns sharply negative (a soft floor, not a hard prune)
    target_trades: int = 30   # trade_count term saturates at 1.0 once total_trades reaches this


def _clip(x: float, lo: float = -_CLIP, hi: float = _CLIP) -> float:
    if x == float("inf"):
        return hi
    if x == float("-inf"):
        return lo
    return max(lo, min(hi, x))


def metric_terms(stats: PerformanceStats, config: ObjectiveConfig) -> dict[str, float]:
    """Every metric normalized to a comparable, roughly O(1) scale, sign
    convention "higher is always better" (max_drawdown's term is a
    penalty, so it is negated). `robustness` is a placeholder (0.0) here
    -- see module docstring; callers wanting the final champion-selection
    score must pass `robustness_override` to weighted_score().
    """
    sb = config.starting_balance or 1.0
    if stats.total_trades < config.min_trades:
        trade_term = -1.0 * (config.min_trades - stats.total_trades) / max(config.min_trades, 1)
    else:
        trade_term = min(stats.total_trades / max(config.target_trades, 1), 1.0)

    return {
        "net_profit": stats.net_profit / sb,
        "profit_factor": _clip(stats.profit_factor),
        "sharpe": stats.sharpe,
        "sortino": stats.sortino,
        "recovery_factor": _clip(stats.recovery_factor),
        "max_drawdown": -abs(stats.max_drawdown_pct) / 100.0,
        # Clipped like profit_factor/recovery_factor/mar_ratio: cagr can
        # legitimately be +-inf on a very short window (e.g. an early
        # pruning checkpoint spanning only a few bars) via performance.py's
        # own extreme-exponent edge case. Never triggers on a normal,
        # already-validated full-window result (cagr there is always
        # comfortably inside +-10 = +-1000%).
        "cagr": _clip(stats.cagr / 100.0),
        "mar_ratio": _clip(stats.calmar),
        "expectancy": stats.expectancy / sb,
        "win_rate": stats.win_rate / 100.0,
        "trade_count": trade_term,
        "robustness": 0.0,
    }


def weighted_score(stats: PerformanceStats, config: ObjectiveConfig,
                    robustness_override: Optional[float] = None) -> float:
    """The single scalar Optuna maximizes per trial (robustness_override
    omitted / None), or the champion-selection score once robustness has
    been computed post-study (robustness_override passed as a [0,1]
    neighborhood-stability score from optimization/robustness.py).
    """
    terms = metric_terms(stats, config)
    if robustness_override is not None:
        terms["robustness"] = robustness_override
    w = config.weights
    total_w = w.total()
    if total_w <= 0:
        raise ValueError("ObjectiveWeights must have a positive total weight")
    # A metric with weight 0 must contribute exactly 0 no matter how
    # degenerate its value is (e.g. an unclipped cagr/expectancy term
    # can legitimately be +-inf for a near-empty window) -- 0 * inf is
    # IEEE-754 nan, which would otherwise silently poison the entire
    # score even though the metric was explicitly excluded.
    total = sum(getattr(w, k) * terms[k] for k in terms if getattr(w, k) != 0.0)
    return total / total_w
