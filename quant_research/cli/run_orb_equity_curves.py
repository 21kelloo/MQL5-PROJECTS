"""CLI: re-run a fixed list of ORB parameter sets over the SAME IS
window and collect their equity curves for visual comparison (the
Optuna study only persisted summary stats per trial via
run_orb_is_oos.py's trial.set_user_attr, not the full equity curve, so
seeing the CURVES requires re-simulating each candidate once).

Parallelized the same way as run_orb_is_oos.py (ProcessPoolExecutor,
each worker loads its own copy of the IS window once and loops over
its assigned share of param sets sequentially) -- safe to reuse ONE
loaded MultiTimeframeData across multiple run_backtest() calls now
that core/bar_data.py's reset() fix landed.

Downsamples each curve to one point per calendar day (last equity of
the day) before writing output -- a 4-year M1 backtest's raw equity
curve is ~2M points, far too many to usefully plot or compare 15-up;
daily resolution is exactly what an equity-curve-SHAPE comparison
needs and keeps the output tiny.

Usage:
    python -m quant_research.cli.run_orb_equity_curves \\
        --symbol NQ.c.0 --dataset-version "GLBX.MDP3_continuous_ohlcv-1m" \\
        --from 2020-01-01 --to 2024-01-01 --n-workers 3 \\
        --trials-json trials.json --out equity_curves.json
"""
from __future__ import annotations

import argparse
import json
import sys
from concurrent.futures import ProcessPoolExecutor, as_completed
from dataclasses import asdict
from pathlib import Path
from typing import Any

if sys.stdout.encoding and sys.stdout.encoding.lower() != "utf-8":
    sys.stdout.reconfigure(encoding="utf-8")
    sys.stderr.reconfigure(encoding="utf-8")

import pandas as pd

from quant_research.config.symbols import futures_spec
from quant_research.core.backtest_engine import RunConfig
from quant_research.core.fills import SameBarTieBreak
from quant_research.core.timeframe import Timeframe
from quant_research.optimization.data_window import load_fold_window
from quant_research.optimization.walk_forward import _run_window
from quant_research.strategies.orb_scalper import ORBScalperStrategy

OUT_DIR = Path(__file__).resolve().parents[1] / "runs" / "orb_is_oos"


def _daily_resample(equity_curve) -> list[dict]:
    if not equity_curve:
        return []
    df = pd.DataFrame({"time": [e.time for e in equity_curve], "equity": [e.equity for e in equity_curve]})
    df["time"] = pd.to_datetime(df["time"])
    df = df.set_index("time").resample("1D").last().dropna()
    return [{"t": t.strftime("%Y-%m-%d"), "eq": round(float(v), 2)} for t, v in df["equity"].items()]


def _worker(items: list[tuple[str, dict]], symbol: str, dataset_version: str, date_from: str, date_to: str,
            starting_balance: float, partial_dir: Path) -> list[dict[str, Any]]:
    spec = futures_spec(symbol)
    data = load_fold_window(ORBScalperStrategy, symbol, dataset_version, Timeframe.M1, date_from, date_to)
    if data is None:
        raise RuntimeError(f"no cached data for {symbol} {date_from} -> {date_to}")

    from_ts = pd.Timestamp(date_from)
    results = []
    for label, params in items:
        run_config = RunConfig(magic=20260814, starting_balance=starting_balance, tie_break=SameBarTieBreak.PESSIMISTIC)
        result, stats = _run_window(ORBScalperStrategy, params, data, spec, run_config, from_ts)
        record = {
            "label": label, "params": params, "stats": asdict(stats),
            "equity_daily": _daily_resample(result.equity_curve),
        }
        results.append(record)
        # Written the moment THIS trial finishes -- not after the whole
        # batch -- so a partial view is available while other trials
        # (possibly much slower ones) are still running.
        (partial_dir / f"{label}.json").write_text(json.dumps(record, indent=2, default=str), encoding="utf-8")
        print(f"  [worker] done: {label} -> trades={stats.total_trades} netP=${stats.net_profit:,.0f}  "
              f"(partial file written)", flush=True)
    return results


def main() -> None:
    p = argparse.ArgumentParser()
    p.add_argument("--symbol", default="NQ.c.0")
    p.add_argument("--dataset-version", default="GLBX.MDP3_continuous_ohlcv-1m")
    p.add_argument("--from", dest="date_from", default="2020-01-01")
    p.add_argument("--to", dest="date_to", default="2024-01-01")
    p.add_argument("--starting-balance", type=float, default=100_000.0)
    p.add_argument("--n-workers", type=int, default=3)
    p.add_argument("--trials-json", required=True, help="JSON file: list of [label, params_dict] pairs")
    p.add_argument("--out", default="equity_curves.json")
    args = p.parse_args()

    items: list[tuple[str, dict]] = [tuple(x) for x in json.loads(Path(args.trials_json).read_text())]
    print(f"=== Computing {len(items)} equity curves: {args.symbol} {args.date_from} -> {args.date_to} ===")

    partial_dir = OUT_DIR / (Path(args.out).stem + "_partial")
    partial_dir.mkdir(parents=True, exist_ok=True)
    print(f"Per-trial results will appear in {partial_dir} as each one finishes.")

    chunks: list[list[tuple[str, dict]]] = [[] for _ in range(args.n_workers)]
    for i, item in enumerate(items):
        chunks[i % args.n_workers].append(item)

    all_results: list[dict[str, Any]] = []
    with ProcessPoolExecutor(max_workers=args.n_workers) as ex:
        futures = [ex.submit(_worker, chunk, args.symbol, args.dataset_version, args.date_from, args.date_to,
                              args.starting_balance, partial_dir) for chunk in chunks if chunk]
        for f in as_completed(futures):
            all_results.extend(f.result())

    out_path = OUT_DIR / args.out
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    out_path.write_text(json.dumps({
        "symbol": args.symbol, "date_from": args.date_from, "date_to": args.date_to,
        "starting_balance": args.starting_balance, "results": all_results,
    }, indent=2, default=str), encoding="utf-8")
    print(f"\nWrote {len(all_results)} equity curves to {out_path}")


if __name__ == "__main__":
    main()
