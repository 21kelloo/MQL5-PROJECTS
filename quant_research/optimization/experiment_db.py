"""Experiment database (Phase B): persists every walk-forward run --
strategy, symbol, dataset, full configuration, per-fold settings,
optimization settings, best parameters, per-fold metrics, aggregate
metrics, and robustness score -- for later comparison across runs.
Plain stdlib sqlite3 (no new dependency), one file, two tables
(experiments, folds) in a straightforward 1:N relationship.
"""
from __future__ import annotations

import json
import sqlite3
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Optional

DEFAULT_DB_PATH = Path(__file__).resolve().parents[1] / "experiments" / "experiments.db"

_SCHEMA = """
CREATE TABLE IF NOT EXISTS experiments (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    created_at TEXT NOT NULL,
    strategy TEXT NOT NULL,
    symbol TEXT NOT NULL,
    provider TEXT,
    dataset_version TEXT,
    config_json TEXT NOT NULL,
    aggregate_metrics_json TEXT,
    robustness_score REAL,
    champion_params_json TEXT,
    notes TEXT
);
CREATE TABLE IF NOT EXISTS folds (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    experiment_id INTEGER NOT NULL REFERENCES experiments(id) ON DELETE CASCADE,
    fold_index INTEGER NOT NULL,
    train_start TEXT, train_end TEXT, test_start TEXT, test_end TEXT,
    n_optuna_trials INTEGER,
    champion_params_json TEXT,
    train_metrics_json TEXT,
    oos_metrics_json TEXT,
    robustness_score REAL
);
CREATE INDEX IF NOT EXISTS idx_folds_experiment ON folds(experiment_id);
"""


def get_connection(db_path: Path = DEFAULT_DB_PATH) -> sqlite3.Connection:
    db_path = Path(db_path)
    db_path.parent.mkdir(parents=True, exist_ok=True)
    conn = sqlite3.connect(str(db_path))
    conn.row_factory = sqlite3.Row
    conn.execute("PRAGMA foreign_keys = ON")
    conn.executescript(_SCHEMA)
    return conn


def save_experiment(conn: sqlite3.Connection, *, strategy: str, symbol: str, provider: str,
                     dataset_version: str, config: dict[str, Any], aggregate_metrics: dict[str, Any],
                     robustness_score: Optional[float], champion_params: dict[str, Any],
                     notes: str = "") -> int:
    cur = conn.execute(
        "INSERT INTO experiments (created_at, strategy, symbol, provider, dataset_version, config_json, "
        "aggregate_metrics_json, robustness_score, champion_params_json, notes) VALUES (?,?,?,?,?,?,?,?,?,?)",
        (datetime.now(timezone.utc).isoformat(), strategy, symbol, provider, dataset_version,
         json.dumps(config, default=str), json.dumps(aggregate_metrics, default=str),
         robustness_score, json.dumps(champion_params, default=str), notes),
    )
    conn.commit()
    return int(cur.lastrowid)


def save_fold(conn: sqlite3.Connection, *, experiment_id: int, fold_index: int, train_start: str,
              train_end: str, test_start: str, test_end: str, n_optuna_trials: int,
              champion_params: dict[str, Any], train_metrics: dict[str, Any], oos_metrics: dict[str, Any],
              robustness_score: Optional[float]) -> int:
    cur = conn.execute(
        "INSERT INTO folds (experiment_id, fold_index, train_start, train_end, test_start, test_end, "
        "n_optuna_trials, champion_params_json, train_metrics_json, oos_metrics_json, robustness_score) "
        "VALUES (?,?,?,?,?,?,?,?,?,?,?)",
        (experiment_id, fold_index, train_start, train_end, test_start, test_end, n_optuna_trials,
         json.dumps(champion_params, default=str), json.dumps(train_metrics, default=str),
         json.dumps(oos_metrics, default=str), robustness_score),
    )
    conn.commit()
    return int(cur.lastrowid)


def _row_to_experiment(row: sqlite3.Row) -> dict[str, Any]:
    d = dict(row)
    for key in ("config_json", "aggregate_metrics_json", "champion_params_json"):
        d[key[:-5]] = json.loads(d.pop(key)) if d[key] else None
    return d


def _row_to_fold(row: sqlite3.Row) -> dict[str, Any]:
    d = dict(row)
    for key in ("champion_params_json", "train_metrics_json", "oos_metrics_json"):
        d[key[:-5]] = json.loads(d.pop(key)) if d[key] else None
    return d


def list_experiments(conn: sqlite3.Connection) -> list[dict[str, Any]]:
    rows = conn.execute("SELECT * FROM experiments ORDER BY id DESC").fetchall()
    return [_row_to_experiment(r) for r in rows]


def load_experiment(conn: sqlite3.Connection, experiment_id: int) -> Optional[dict[str, Any]]:
    row = conn.execute("SELECT * FROM experiments WHERE id = ?", (experiment_id,)).fetchone()
    return _row_to_experiment(row) if row else None


def load_folds(conn: sqlite3.Connection, experiment_id: int) -> list[dict[str, Any]]:
    rows = conn.execute("SELECT * FROM folds WHERE experiment_id = ? ORDER BY fold_index", (experiment_id,)).fetchall()
    return [_row_to_fold(r) for r in rows]
