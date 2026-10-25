"""FastAPI application: the ONLY new "layer" in this whole feature.
Every route here does nothing but call into gui/backend/registry.py,
gui/backend/jobs.py, gui/backend/persistence.py, or the runners --
none of which contain any trading/statistics logic of their own. The
actual backtest/walk-forward/IS-OOS math is 100% the existing
quant_research engine (core/backtest_engine.py, core/performance.py,
optimization/walk_forward.py), unchanged.

Run with (from the repo root, so `quant_research` and `gui` both
import cleanly):
    uvicorn gui.backend.app:app --port 8000
Do NOT pass --reload: the job manager owns a ProcessPoolExecutor and a
multiprocessing.Manager, both of which the auto-reloader's watchdog
process can leave in a bad state across reloads.
"""
from __future__ import annotations

from fastapi import FastAPI, HTTPException
from fastapi.middleware.cors import CORSMiddleware

from gui.backend import persistence
from gui.backend.jobs import get_job_manager
from gui.backend.registry import StrategyInfo, list_datasets, list_strategies, param_spec_to_json
from gui.backend.runners.price_bars import get_price_bars
from gui.backend.schemas import BacktestRequest, IsOosRequest, SaveConfigRequest, WalkForwardRequest

app = FastAPI(title="Quant Backtester API")

app.add_middleware(
    CORSMiddleware,
    allow_origins=["http://localhost:5173", "http://127.0.0.1:5173"],
    allow_methods=["*"],
    allow_headers=["*"],
)


def _strategy_info_to_json(info: StrategyInfo) -> dict:
    return {
        "key": info.key, "name": info.name, "class_name": info.class_name,
        "description": info.description, "required_timeframes": info.required_timeframes,
        "params": [param_spec_to_json(k, v) for k, v in info.params.items()],
    }


@app.get("/api/strategies")
def get_strategies():
    return [_strategy_info_to_json(s) for s in list_strategies()]


@app.get("/api/datasets")
def get_datasets():
    return [
        {"symbol": d.symbol, "dataset_version": d.dataset_version, "timeframes": d.timeframes,
         "date_from": d.date_from, "date_to": d.date_to}
        for d in list_datasets()
    ]


@app.post("/api/backtest")
def post_backtest(req: BacktestRequest):
    job_id = get_job_manager().submit("backtest", req.model_dump())
    return {"job_id": job_id}


@app.post("/api/walkforward")
def post_walkforward(req: WalkForwardRequest):
    job_id = get_job_manager().submit("walkforward", req.model_dump())
    return {"job_id": job_id}


@app.post("/api/isoos")
def post_isoos(req: IsOosRequest):
    job_id = get_job_manager().submit("isoos", req.model_dump())
    return {"job_id": job_id}


@app.get("/api/jobs/{job_id}")
def get_job(job_id: str):
    status = get_job_manager().status(job_id)
    if status.get("status") == "not_found":
        raise HTTPException(status_code=404, detail="Job not found")
    return status


@app.get("/api/results")
def get_results(limit: int = 50):
    return persistence.list_results(limit=limit)


@app.get("/api/results/{result_id}")
def get_result(result_id: str):
    data = persistence.get_result(result_id)
    if data is None:
        raise HTTPException(status_code=404, detail="Result not found")
    return data


@app.post("/api/configs")
def post_config(req: SaveConfigRequest):
    config_id = persistence.save_config(req.name, req.kind, req.request)
    return {"id": config_id}


@app.get("/api/configs")
def get_configs(kind: str | None = None):
    return persistence.list_configs(kind)


@app.delete("/api/configs/{config_id}")
def delete_config(config_id: str):
    ok = persistence.delete_config(config_id)
    if not ok:
        raise HTTPException(status_code=404, detail="Config not found")
    return {"deleted": True}


@app.get("/api/price-bars")
def price_bars(symbol: str, dataset_version: str, timeframe: str, date_from: str, date_to: str):
    """Plain `def` (not `async def`): FastAPI runs sync routes in its
    own threadpool automatically, so this parquet read/slice never
    blocks the event loop even though it isn't awaited."""
    return get_price_bars(symbol, dataset_version, timeframe, date_from, date_to)


@app.get("/api/health")
def health():
    return {"status": "ok"}
