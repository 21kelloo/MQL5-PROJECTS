"""Background job execution so the API never blocks on a long-running
backtest/walk-forward/IS-OOS run. Runs each job in its OWN OS process
(ProcessPoolExecutor), not a thread -- the engine's simulation loop is
tight, GIL-holding pure-Python/numpy, so a thread would still stall
FastAPI's event loop exactly as badly as running it inline. Progress
is published through a multiprocessing.Manager dict the worker writes
into via the SAME on_checkpoint/on_fold_complete hooks the engine
already exposes for Optuna pruning -- real percentages, not simulated
ones (per the product spec's explicit "never display fake progress").
"""
from __future__ import annotations

import multiprocessing
import traceback
import uuid
from concurrent.futures import ProcessPoolExecutor
from typing import Any, Callable

from gui.backend import persistence
from gui.backend.runners.backtest_runner import run_backtest_job
from gui.backend.runners.isoos_runner import run_isoos_job
from gui.backend.runners.walkforward_runner import run_walkforward_job

_RUNNERS: dict[str, Callable] = {
    "backtest": run_backtest_job,
    "walkforward": run_walkforward_job,
    "isoos": run_isoos_job,
}


class JobManager:
    def __init__(self, max_workers: int = 2):
        self._mp_manager = multiprocessing.Manager()
        self._progress = self._mp_manager.dict()
        self._executor = ProcessPoolExecutor(max_workers=max_workers)
        self._jobs: dict[str, dict[str, Any]] = {}

    def submit(self, kind: str, request: dict[str, Any]) -> str:
        if kind not in _RUNNERS:
            raise KeyError(f"Unknown job kind {kind!r}")
        job_id = uuid.uuid4().hex[:12]
        self._progress[job_id] = {"status": "queued", "stage": "queued", "progress_pct": 0.0}
        future = self._executor.submit(_RUNNERS[kind], self._progress, job_id, request)
        self._jobs[job_id] = {"kind": kind, "future": future, "request": request}
        return job_id

    def status(self, job_id: str) -> dict[str, Any]:
        job = self._jobs.get(job_id)
        if job is None:
            return {"job_id": job_id, "kind": "unknown", "status": "not_found"}

        base: dict[str, Any] = dict(self._progress.get(job_id, {"status": "queued"}))
        base["job_id"] = job_id
        base["kind"] = job["kind"]

        future = job["future"]
        if future.done():
            exc = future.exception()
            if exc is not None:
                base["status"] = "error"
                base["error"] = str(exc)
                base["traceback"] = "".join(traceback.format_exception(type(exc), exc, exc.__traceback__))
            else:
                base["status"] = "done"
                base["progress_pct"] = 100.0
                base["result"] = future.result()
                if "result_id" not in job:
                    job["result_id"] = persistence.save_result(job["kind"], base["result"])
                base["result_id"] = job["result_id"]
        return base

    def shutdown(self) -> None:
        self._executor.shutdown(wait=False, cancel_futures=True)
        self._mp_manager.shutdown()


_manager: JobManager | None = None


def get_job_manager() -> JobManager:
    global _manager
    if _manager is None:
        _manager = JobManager()
    return _manager
