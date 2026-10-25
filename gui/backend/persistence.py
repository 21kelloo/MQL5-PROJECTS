"""Simple local JSON-file persistence for completed runs and saved
parameter configurations -- deliberately not a database, per the
product spec's own "keep this simple, do not introduce Postgres"
instruction for V1.
"""
from __future__ import annotations

import json
import uuid
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Optional

DATA_DIR = Path(__file__).resolve().parents[1] / "data"
RESULTS_DIR = DATA_DIR / "results"
CONFIGS_DIR = DATA_DIR / "configs"
RESULTS_DIR.mkdir(parents=True, exist_ok=True)
CONFIGS_DIR.mkdir(parents=True, exist_ok=True)


def save_result(kind: str, result: dict[str, Any]) -> str:
    result_id = uuid.uuid4().hex[:12]
    payload = {"id": result_id, "kind": kind, "created_at": datetime.now(timezone.utc).isoformat(), "result": result}
    (RESULTS_DIR / f"{result_id}.json").write_text(json.dumps(payload, indent=2, default=str), encoding="utf-8")
    return result_id


def _summarize(data: dict[str, Any]) -> dict[str, Any]:
    kind = data.get("kind")
    result = data.get("result", {}) or {}
    req = result.get("request", {}) or {}
    summary = {
        "id": data["id"], "kind": kind, "created_at": data["created_at"],
        "strategy_key": req.get("strategy_key"), "symbol": req.get("symbol"),
        "date_from": req.get("date_from"), "date_to": req.get("date_to"),
    }
    if kind == "backtest":
        stats = result.get("stats", {}) or {}
        summary.update({"net_profit": stats.get("net_profit"), "total_return_pct": stats.get("total_return_pct"),
                         "profit_factor": stats.get("profit_factor"), "max_drawdown_pct": stats.get("max_drawdown_pct"),
                         "total_trades": stats.get("total_trades")})
    elif kind == "walkforward":
        agg = result.get("aggregate_oos_stats") or {}
        wf_summary = result.get("summary", {}) or {}
        summary.update({"n_windows": wf_summary.get("n_windows"), "avg_oos_return_pct": wf_summary.get("avg_oos_return_pct"),
                         "net_profit": agg.get("net_profit"), "profit_factor": agg.get("profit_factor")})
    elif kind == "isoos":
        oos_stats = (result.get("out_of_sample") or {}).get("stats", {}) or {}
        summary.update({"oos_return_pct": oos_stats.get("total_return_pct"), "oos_profit_factor": oos_stats.get("profit_factor")})
    return summary


def list_results(limit: int = 50) -> list[dict[str, Any]]:
    files = sorted(RESULTS_DIR.glob("*.json"), key=lambda p: p.stat().st_mtime, reverse=True)[:limit]
    out = []
    for f in files:
        try:
            out.append(_summarize(json.loads(f.read_text(encoding="utf-8"))))
        except Exception:
            continue
    return out


def get_result(result_id: str) -> Optional[dict[str, Any]]:
    f = RESULTS_DIR / f"{result_id}.json"
    if not f.exists():
        return None
    return json.loads(f.read_text(encoding="utf-8"))


def save_config(name: str, kind: str, request: dict[str, Any]) -> str:
    config_id = uuid.uuid4().hex[:12]
    payload = {"id": config_id, "name": name, "kind": kind, "request": request,
               "created_at": datetime.now(timezone.utc).isoformat()}
    (CONFIGS_DIR / f"{config_id}.json").write_text(json.dumps(payload, indent=2, default=str), encoding="utf-8")
    return config_id


def list_configs(kind: Optional[str] = None) -> list[dict[str, Any]]:
    files = sorted(CONFIGS_DIR.glob("*.json"), key=lambda p: p.stat().st_mtime, reverse=True)
    out = []
    for f in files:
        try:
            data = json.loads(f.read_text(encoding="utf-8"))
        except Exception:
            continue
        if kind is None or data.get("kind") == kind:
            out.append(data)
    return out


def delete_config(config_id: str) -> bool:
    f = CONFIGS_DIR / f"{config_id}.json"
    if f.exists():
        f.unlink()
        return True
    return False
