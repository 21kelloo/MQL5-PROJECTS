"""CLI: save a complete, reproducible experiment configuration -- the
.set/JSON/CSV parameter bundle (export.py) PLUS symbol/date range,
required MT5 Tester settings, every internal Python-only assumption,
achieved results, and the environment it ran under (experiment_config.py).

Usage:
    python -m quant_research.cli.run_save_experiment --name USTEC_2026-06-01_2026-08-10_defaults \
        --symbol USTEC --from 2026-06-01 --to 2026-08-10 \
        --results-stats quant_research\\runs\\backtest_20260810_140756_stats.json
"""
from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

if sys.stdout.encoding and sys.stdout.encoding.lower() != "utf-8":
    sys.stdout.reconfigure(encoding="utf-8")
    sys.stderr.reconfigure(encoding="utf-8")

from quant_research.config.symbols import spec_from_mt5
from quant_research.core.backtest_engine import RunConfig
from quant_research.data import mt5_downloader
from quant_research.reporting.experiment_config import build_experiment_manifest
from quant_research.reporting.export import export_full
from quant_research.strategies.nas100_vwap_pullback import NAS100VWAPPullbackStrategy

OUT_DIR = Path(__file__).resolve().parents[1] / "exports"


def main() -> None:
    parser = argparse.ArgumentParser(description="Save a complete, reproducible experiment configuration.")
    parser.add_argument("--name", required=True)
    parser.add_argument("--symbol", default="USTEC")
    parser.add_argument("--from", dest="date_from", required=True)
    parser.add_argument("--to", dest="date_to", required=True)
    parser.add_argument("--params", default=None, help="path to a JSON file of trading param overrides")
    parser.add_argument("--results-stats", default=None, help="path to a run_backtest.py *_stats.json file")
    parser.add_argument("--starting-balance", type=float, default=10_000.0)
    parser.add_argument("--magic", type=int, default=20260808)
    parser.add_argument("--notes", default="")
    args = parser.parse_args()

    mt5 = mt5_downloader.connect()
    try:
        spec = spec_from_mt5(args.symbol, mt5)
        manifest = build_experiment_manifest(
            symbol=args.symbol, date_from=args.date_from, date_to=args.date_to,
            symbol_spec=spec, run_config=RunConfig(magic=args.magic, starting_balance=args.starting_balance),
            reproduce_commands=[
                f"python -m quant_research.cli.run_download --symbol {args.symbol} --from {args.date_from} --to {args.date_to}",
                f"python -m quant_research.cli.run_backtest --symbol {args.symbol} --from {args.date_from} --to {args.date_to}",
                f"python -m quant_research.cli.run_export --name {args.name}" + (f" --params {args.params}" if args.params else ""),
            ],
            results_stats_path=args.results_stats, mt5_module=mt5, notes=args.notes,
        )
    finally:
        mt5_downloader.shutdown(mt5)

    params = json.loads(Path(args.params).read_text()) if args.params else None
    paths = export_full(NAS100VWAPPullbackStrategy, OUT_DIR, args.name, params=params, extra_manifest=manifest)
    for kind, path in paths.items():
        print(f"{kind}: {path}")


if __name__ == "__main__":
    main()
