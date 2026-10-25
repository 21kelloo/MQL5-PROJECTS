"""optimization/optuna_search.py (ParamSpec -> Optuna search space) and
optimization/objective.py (configurable multi-metric weighted score).
"""
import optuna
import pytest

from quant_research.core.performance import PerformanceStats
from quant_research.core.strategy_base import ParamSpec
from quant_research.optimization.objective import ObjectiveConfig, ObjectiveWeights, weighted_score
from quant_research.optimization.optuna_search import RangeOverride, suggest_params

PARAM_SPACE = {
    "trend_threshold_pct": ParamSpec("InpX", 0.10, low=0.02, high=0.50, step=0.01, kind="float"),
    "stop_loss_points": ParamSpec("InpY", 80, low=20, high=200, step=5, kind="int"),
    "lot_mode": ParamSpec("InpZ", "FIXED_LOTS", choices=["FIXED_LOTS", "FIXED_DOLLARS"], kind="categorical"),
    "use_auto_dst": ParamSpec("InpW", True, kind="bool"),
    "no_range": ParamSpec("InpV", 5, kind="int"),  # deliberately missing low/high
}


def test_suggest_params_respects_declared_ranges():
    study = optuna.create_study(direction="maximize", sampler=optuna.samplers.RandomSampler(seed=1))

    def objective(trial):
        params = suggest_params(trial, PARAM_SPACE, ["trend_threshold_pct", "stop_loss_points", "lot_mode", "use_auto_dst"])
        assert 0.02 <= params["trend_threshold_pct"] <= 0.50
        assert 20 <= params["stop_loss_points"] <= 200
        assert params["lot_mode"] in ("FIXED_LOTS", "FIXED_DOLLARS")
        assert params["use_auto_dst"] in (True, False)
        return 1.0

    study.optimize(objective, n_trials=15)
    assert len(study.trials) == 15


def test_suggest_params_missing_range_raises():
    study = optuna.create_study(direction="maximize")

    def objective(trial):
        return suggest_params(trial, PARAM_SPACE, ["no_range"])["no_range"]

    with pytest.raises(ValueError):
        study.optimize(objective, n_trials=1)


def test_suggest_params_range_override_narrows_search_without_touching_param_space():
    study = optuna.create_study(direction="maximize", sampler=optuna.samplers.RandomSampler(seed=2))
    overrides = {"stop_loss_points": RangeOverride(low=10, high=100, step=1)}

    def objective(trial):
        params = suggest_params(trial, PARAM_SPACE, ["stop_loss_points"], range_overrides=overrides)
        assert 10 <= params["stop_loss_points"] <= 100
        return 1.0

    study.optimize(objective, n_trials=20)
    # The underlying ParamSpec itself must be completely untouched.
    assert PARAM_SPACE["stop_loss_points"].low == 20
    assert PARAM_SPACE["stop_loss_points"].high == 200


def test_suggest_params_range_override_partial_fields_fall_back_to_param_space():
    study = optuna.create_study(direction="maximize", sampler=optuna.samplers.RandomSampler(seed=3))
    # Only override `low` -- high/step should still come from PARAM_SPACE (200 / 5).
    overrides = {"stop_loss_points": RangeOverride(low=150)}

    def objective(trial):
        params = suggest_params(trial, PARAM_SPACE, ["stop_loss_points"], range_overrides=overrides)
        assert 150 <= params["stop_loss_points"] <= 200
        return 1.0

    study.optimize(objective, n_trials=10)


def test_suggest_params_without_override_is_unaffected():
    study = optuna.create_study(direction="maximize", sampler=optuna.samplers.RandomSampler(seed=4))

    def objective(trial):
        params = suggest_params(trial, PARAM_SPACE, ["stop_loss_points"], range_overrides=None)
        assert 20 <= params["stop_loss_points"] <= 200
        return 1.0

    study.optimize(objective, n_trials=10)


def test_suggest_params_unknown_key_raises():
    study = optuna.create_study(direction="maximize")

    def objective(trial):
        suggest_params(trial, PARAM_SPACE, ["not_a_real_param"])
        return 0.0

    with pytest.raises(KeyError):
        study.optimize(objective, n_trials=1)


def _stats(**overrides) -> PerformanceStats:
    defaults = dict(total_trades=30, wins=20, losses=10, win_rate=66.7, net_profit=5000.0,
                     gross_profit=8000.0, gross_loss=-3000.0, profit_factor=2.67, expectancy=166.7,
                     avg_win=400.0, avg_loss=-300.0, largest_win=900.0, largest_loss=-500.0,
                     max_drawdown=-1000.0, max_drawdown_pct=-4.0, sharpe=1.5, sortino=2.0,
                     calmar=3.0, recovery_factor=5.0, cagr=12.0, total_return_pct=5.0,
                     same_bar_sl_tp_conflicts=0)
    defaults.update(overrides)
    return PerformanceStats(**defaults)


def test_weighted_score_higher_sharpe_scores_higher_all_else_equal():
    config = ObjectiveConfig(weights=ObjectiveWeights(sharpe=1.0, sortino=0, max_drawdown=0, mar_ratio=0,
                                                        trade_count=0, robustness=0))
    low = weighted_score(_stats(sharpe=0.5), config)
    high = weighted_score(_stats(sharpe=2.5), config)
    assert high > low


def test_weighted_score_penalizes_larger_drawdown():
    config = ObjectiveConfig(weights=ObjectiveWeights(sharpe=0, sortino=0, max_drawdown=1.0, mar_ratio=0,
                                                        trade_count=0, robustness=0))
    small_dd = weighted_score(_stats(max_drawdown_pct=-2.0), config)
    big_dd = weighted_score(_stats(max_drawdown_pct=-20.0), config)
    assert small_dd > big_dd


def test_weighted_score_trade_count_floor_penalizes_too_few_trades():
    config = ObjectiveConfig(weights=ObjectiveWeights(sharpe=0, sortino=0, max_drawdown=0, mar_ratio=0,
                                                        trade_count=1.0, robustness=0),
                              min_trades=10, target_trades=30)
    starved = weighted_score(_stats(total_trades=2), config)
    healthy = weighted_score(_stats(total_trades=30), config)
    assert healthy > starved
    assert starved < 0   # below the floor must be a genuine penalty, not just "less good"


def test_weighted_score_robustness_override_is_used_when_provided():
    config = ObjectiveConfig(weights=ObjectiveWeights(sharpe=0, sortino=0, max_drawdown=0, mar_ratio=0,
                                                        trade_count=0, robustness=1.0))
    stats = _stats()
    low = weighted_score(stats, config, robustness_override=0.1)
    high = weighted_score(stats, config, robustness_override=0.9)
    assert high > low
    # Without an override, robustness contributes exactly 0 regardless of weight.
    default = weighted_score(stats, config)
    assert default == pytest.approx(0.0)


def test_weighted_score_infinite_profit_factor_does_not_blow_up():
    config = ObjectiveConfig(weights=ObjectiveWeights(sharpe=0, sortino=0, max_drawdown=0, mar_ratio=0,
                                                        trade_count=0, robustness=0, profit_factor=1.0))
    score = weighted_score(_stats(profit_factor=float("inf")), config)
    assert score == pytest.approx(10.0)   # clipped, not inf/nan


def test_zero_weight_metric_never_poisons_score_even_if_its_value_is_infinite():
    # A metric excluded via weight=0 must contribute exactly 0, even
    # when its own value is +-inf (e.g. cagr on a near-empty window) --
    # 0 * inf is IEEE-754 nan, which must never leak into the score.
    config = ObjectiveConfig(weights=ObjectiveWeights(sharpe=1.0, sortino=0, max_drawdown=0, mar_ratio=0,
                                                        trade_count=0, robustness=0, cagr=0.0))
    score = weighted_score(_stats(cagr=float("inf")), config)
    assert score == score  # not nan
    score2 = weighted_score(_stats(cagr=float("-inf")), config)
    assert score2 == score2  # not nan
    assert score == score2 == weighted_score(_stats(cagr=0.0), config)


def test_extreme_cagr_is_clipped_not_left_infinite():
    config = ObjectiveConfig(weights=ObjectiveWeights(sharpe=0, sortino=0, max_drawdown=0, mar_ratio=0,
                                                        trade_count=0, robustness=0, cagr=1.0))
    score = weighted_score(_stats(cagr=float("inf")), config)
    assert score == pytest.approx(10.0)
    score2 = weighted_score(_stats(cagr=float("-inf")), config)
    assert score2 == pytest.approx(-10.0)


def test_zero_total_weight_raises():
    config = ObjectiveConfig(weights=ObjectiveWeights(net_profit=0, profit_factor=0, sharpe=0, sortino=0,
                                                        recovery_factor=0, max_drawdown=0, cagr=0, mar_ratio=0,
                                                        expectancy=0, win_rate=0, trade_count=0, robustness=0))
    with pytest.raises(ValueError):
        weighted_score(_stats(), config)
