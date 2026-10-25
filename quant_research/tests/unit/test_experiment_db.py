"""optimization/experiment_db.py: every walk-forward experiment (and
its per-fold detail) must be persisted and retrievable for later
comparison across runs.
"""
from quant_research.optimization import experiment_db as db


def test_save_and_load_experiment_round_trips(tmp_path):
    conn = db.get_connection(tmp_path / "exp.db")
    exp_id = db.save_experiment(
        conn, strategy="NAS100VWAPPullbackStrategy", symbol="NQ.c.0", provider="databento",
        dataset_version="v1", config={"mode": "anchored", "n_trials": 50},
        aggregate_metrics={"sharpe": 1.2, "net_profit": 5000.0},
        robustness_score=0.87, champion_params={"trend_threshold_pct": 0.12}, notes="smoke test",
    )
    assert exp_id > 0

    loaded = db.load_experiment(conn, exp_id)
    assert loaded["strategy"] == "NAS100VWAPPullbackStrategy"
    assert loaded["symbol"] == "NQ.c.0"
    assert loaded["config"] == {"mode": "anchored", "n_trials": 50}
    assert loaded["aggregate_metrics"]["sharpe"] == 1.2
    assert loaded["robustness_score"] == 0.87
    assert loaded["champion_params"]["trend_threshold_pct"] == 0.12
    assert loaded["notes"] == "smoke test"


def test_save_and_load_folds_round_trips(tmp_path):
    conn = db.get_connection(tmp_path / "exp.db")
    exp_id = db.save_experiment(conn, strategy="S", symbol="SYM", provider="p", dataset_version="v1",
                                 config={}, aggregate_metrics={}, robustness_score=None, champion_params={})
    db.save_fold(conn, experiment_id=exp_id, fold_index=0, train_start="2010-01-01", train_end="2014-01-01",
                 test_start="2014-01-01", test_end="2015-01-01", n_optuna_trials=50,
                 champion_params={"a": 1}, train_metrics={"sharpe": 1.0}, oos_metrics={"sharpe": 0.8},
                 robustness_score=0.9)
    db.save_fold(conn, experiment_id=exp_id, fold_index=1, train_start="2010-01-01", train_end="2015-01-01",
                 test_start="2015-01-01", test_end="2016-01-01", n_optuna_trials=50,
                 champion_params={"a": 2}, train_metrics={"sharpe": 1.1}, oos_metrics={"sharpe": 0.9},
                 robustness_score=0.85)

    folds = db.load_folds(conn, exp_id)
    assert len(folds) == 2
    assert [f["fold_index"] for f in folds] == [0, 1]   # ordered
    assert folds[0]["champion_params"] == {"a": 1}
    assert folds[1]["oos_metrics"]["sharpe"] == 0.9


def test_list_experiments_returns_newest_first(tmp_path):
    conn = db.get_connection(tmp_path / "exp.db")
    id1 = db.save_experiment(conn, strategy="S1", symbol="SYM", provider="p", dataset_version="v1",
                              config={}, aggregate_metrics={}, robustness_score=None, champion_params={})
    id2 = db.save_experiment(conn, strategy="S2", symbol="SYM", provider="p", dataset_version="v1",
                              config={}, aggregate_metrics={}, robustness_score=None, champion_params={})
    experiments = db.list_experiments(conn)
    assert [e["id"] for e in experiments] == [id2, id1]


def test_load_missing_experiment_returns_none(tmp_path):
    conn = db.get_connection(tmp_path / "exp.db")
    assert db.load_experiment(conn, 999) is None


def test_db_persists_across_reconnect(tmp_path):
    path = tmp_path / "persist.db"
    conn1 = db.get_connection(path)
    exp_id = db.save_experiment(conn1, strategy="S", symbol="SYM", provider="p", dataset_version="v1",
                                 config={}, aggregate_metrics={}, robustness_score=None, champion_params={})
    conn1.close()

    conn2 = db.get_connection(path)
    loaded = db.load_experiment(conn2, exp_id)
    assert loaded is not None
    assert loaded["strategy"] == "S"
