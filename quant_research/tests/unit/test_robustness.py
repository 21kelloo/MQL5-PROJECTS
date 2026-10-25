"""optimization/robustness.py: the core anti-overfitting claim --
"prefer parameter sets consistently profitable across multiple folds;
avoid unstable/narrow parameter peaks" -- proven directly with a
synthetic scenario: a broad, stable plateau of moderately-good trials
around param_a=3, versus one isolated, higher-raw-score spike at
param_a=8 with no similarly-good neighbors. The champion must be a
plateau trial, not the spike, even though the spike's raw score is
higher.
"""
import pytest

from quant_research.core.performance import PerformanceStats
from quant_research.core.strategy_base import ParamSpec
from quant_research.optimization.objective import ObjectiveConfig, ObjectiveWeights, weighted_score
from quant_research.optimization.robustness import TrialRecord, compute_robustness, select_champion

PARAM_SPACE = {"param_a": ParamSpec("InpA", 5.0, low=0.0, high=10.0, step=0.1, kind="float")}
# robustness weight (1.5) deliberately outweighs sharpe (1.0) here so the
# test can cleanly demonstrate "robustness beats raw score" -- with a
# smaller robustness weight the isolated spike's raw-score advantage
# could mathematically never be overcome regardless of how robust the
# plateau is (robustness_score is bounded to [0,1], so the max possible
# swing is robustness_weight itself).
CONFIG = ObjectiveConfig(weights=ObjectiveWeights(
    sharpe=1.0, sortino=0, max_drawdown=0, mar_ratio=0, trade_count=0, robustness=1.5,
    net_profit=0, profit_factor=0, recovery_factor=0, cagr=0, expectancy=0, win_rate=0,
))


def _stats(sharpe: float) -> PerformanceStats:
    return PerformanceStats(
        total_trades=30, wins=20, losses=10, win_rate=66.0, net_profit=1000.0, gross_profit=2000.0,
        gross_loss=-1000.0, profit_factor=2.0, expectancy=33.3, avg_win=100.0, avg_loss=-100.0,
        largest_win=200.0, largest_loss=-150.0, max_drawdown=-500.0, max_drawdown_pct=-5.0,
        sharpe=sharpe, sortino=sharpe, calmar=1.0, recovery_factor=2.0, cagr=10.0,
        total_return_pct=10.0, same_bar_sl_tp_conflicts=0,
    )


def _trial(number: int, param_a: float, sharpe: float) -> TrialRecord:
    stats = _stats(sharpe)
    raw = weighted_score(stats, CONFIG)   # robustness_override=None -> robustness contributes 0, as during live search
    return TrialRecord(trial_number=number, params={"param_a": param_a}, stats=stats, raw_score=raw)


def _build_trials() -> list[TrialRecord]:
    trials = []
    n = 0
    # Broad, stable plateau: several nearby points, all decently good.
    for x in (2.8, 2.9, 3.0, 3.1, 3.2, 2.95, 3.05):
        trials.append(_trial(n, x, sharpe=1.0)); n += 1
    # Isolated narrow spike: ONE point, higher raw score, no good neighbors nearby.
    trials.append(_trial(n, 8.0, sharpe=1.6)); n += 1
    # Low-scoring background filler, spread across the rest of the space.
    for x in (0.5, 1.5, 5.0, 6.5, 9.5, 0.2, 9.8):
        trials.append(_trial(n, x, sharpe=0.1)); n += 1
    return trials


def test_spike_has_highest_raw_score_but_not_highest_robustness():
    trials = _build_trials()
    spike = next(t for t in trials if t.params["param_a"] == 8.0)
    assert spike.raw_score == max(t.raw_score for t in trials)   # sanity: spike really is the raw-score winner

    results = compute_robustness(trials, PARAM_SPACE, ["param_a"], CONFIG, bandwidth=0.03)
    spike_result = next(r for r in results if r.params["param_a"] == 8.0)
    plateau_results = [r for r in results if 2.5 <= r.params["param_a"] <= 3.5]

    best_plateau_robustness = max(r.robustness_score for r in plateau_results)
    assert best_plateau_robustness > spike_result.robustness_score


def test_champion_is_a_plateau_trial_not_the_isolated_spike():
    trials = _build_trials()
    results = compute_robustness(trials, PARAM_SPACE, ["param_a"], CONFIG, bandwidth=0.03)
    champion = select_champion(results)
    assert 2.5 <= champion.params["param_a"] <= 3.5, (
        f"expected a plateau champion near param_a=3, got param_a={champion.params['param_a']} "
        f"(the isolated raw-score-maximizing spike at param_a=8 should have LOST on robustness)"
    )


def test_plateau_trials_flagged_as_stable_spike_is_not():
    trials = _build_trials()
    results = compute_robustness(trials, PARAM_SPACE, ["param_a"], CONFIG, bandwidth=0.03)
    plateau_center = next(r for r in results if r.params["param_a"] == 3.0)
    spike = next(r for r in results if r.params["param_a"] == 8.0)
    assert plateau_center.is_stable_plateau is True
    assert spike.is_stable_plateau is False


def test_categorical_mismatch_excluded_from_neighborhood():
    param_space = {
        "param_a": ParamSpec("InpA", 5.0, low=0.0, high=10.0, kind="float"),
        "mode": ParamSpec("InpM", "A", choices=["A", "B"], kind="categorical"),
    }
    trials = [
        TrialRecord(0, {"param_a": 3.0, "mode": "A"}, _stats(1.0), 1.0),
        TrialRecord(1, {"param_a": 3.05, "mode": "B"}, _stats(1.0), 1.0),  # same param_a, DIFFERENT mode -> not a neighbor
        TrialRecord(2, {"param_a": 3.02, "mode": "A"}, _stats(1.0), 1.0),  # same mode -> IS a neighbor
    ]
    results = compute_robustness(trials, param_space, ["param_a", "mode"], CONFIG, bandwidth=0.03)
    r0 = next(r for r in results if r.trial_number == 0)
    # Only trial 2 (matching mode, param_a very close) should count as a
    # real neighbor -- trial 1 (mismatched mode) must contribute nothing,
    # so the effective neighbor count is close to exactly one, not two.
    assert r0.effective_neighbor_count == pytest.approx(1.0, rel=1e-2)


def test_empty_trials_returns_empty():
    assert compute_robustness([], PARAM_SPACE, ["param_a"], CONFIG) == []


def test_select_champion_on_empty_raises():
    with pytest.raises(ValueError):
        select_champion([])
