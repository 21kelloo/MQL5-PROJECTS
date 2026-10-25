"""Pydantic request/response models for the GUI API. Kept separate
from registry.py/runners so the wire format is one obvious place to
look, independent of how the engine itself represents things.
"""
from __future__ import annotations

from typing import Any, Optional

from pydantic import BaseModel


class BacktestRequest(BaseModel):
    strategy_key: str
    symbol: str
    dataset_version: str
    date_from: str
    date_to: str
    starting_balance: float = 100_000.0
    params: dict[str, Any] = {}


class WalkForwardRequest(BaseModel):
    strategy_key: str
    symbol: str
    dataset_version: str
    date_from: str
    date_to: str
    starting_balance: float = 100_000.0
    params: dict[str, Any] = {}          # fixed params (used as-is on every fold unless overridden by optimize_keys)
    mode: str = "anchored"                # "anchored" | "rolling"
    initial_train_days: int = 180
    oos_days: int = 30
    step_days: int = 30
    purge_hours: float = 24.0
    embargo_hours: float = 24.0
    warmup_days: float = 3.0
    optimize_keys: list[str] = []         # empty = no re-optimization, every fold just tests `params` as-is
    n_trials: int = 20
    seed: int = 42


class IsOosRequest(BaseModel):
    strategy_key: str
    symbol: str
    dataset_version: str
    date_from: str
    date_to: str
    split_pct: float = 70.0               # % of the date range assigned to in-sample
    starting_balance: float = 100_000.0
    params: dict[str, Any] = {}


class SaveConfigRequest(BaseModel):
    name: str
    kind: str                              # "backtest" | "walkforward" | "isoos"
    request: dict[str, Any]


class JobStatus(BaseModel):
    job_id: str
    kind: str
    status: str                            # "queued" | "running" | "done" | "error"
    stage: Optional[str] = None
    progress_pct: Optional[float] = None
    detail: Optional[str] = None
    result: Optional[dict[str, Any]] = None
    error: Optional[str] = None
    traceback: Optional[str] = None
