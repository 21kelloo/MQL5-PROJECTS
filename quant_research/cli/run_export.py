"""CLI: export a strategy's parameter set to .set/JSON/CSV, straight
from the Python configuration (the single source of truth) -- no
separately hand-maintained EA input list.

Usage:
    python -m quant_research.cli.run_export --name parity_run_2026-06-01_2026-08-10
    python -m quant_research.cli.run_export --name my_wf_champion --params path/to/params.json
"""
from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

if sys.stdout.encoding and sys.stdout.encoding.lower() != "utf-8":
    sys.stdout.reconfigure(encoding="utf-8")
    sys.stderr.reconfigure(encoding="utf-8")

from quant_research.reporting.export import export_full
from quant_research.strategies.nas100_vwap_pullback import NAS100VWAPPullbackStrategy

OUT_DIR = Path(__file__).resolve().parents[1] / "exports"


def main() -> None:
    parser = argparse.ArgumentParser(description="Export a .set/JSON/CSV parameter bundle for MT5.")
    parser.add_argument("--name", required=True, help="Output file base name (no extension)")
    parser.add_argument("--params", default=None, help="path to a JSON file of trading param overrides")
    parser.add_argument("--manifest", default=None, help="path to a JSON file of extra manifest fields")
    args = parser.parse_args()

    params = json.loads(Path(args.params).read_text()) if args.params else None
    manifest = json.loads(Path(args.manifest).read_text()) if args.manifest else None

    paths = export_full(NAS100VWAPPullbackStrategy, OUT_DIR, args.name, params=params, extra_manifest=manifest)
    for kind, path in paths.items():
        print(f"{kind}: {path}")


if __name__ == "__main__":
    main()
