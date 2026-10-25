"""CLI: a single, fixed-parameter backtest of VWAPHolyGrailStrategy
against cached provider data. Sibling of run_provider_backtest.py (that
one is specific to NAS100VWAPPullbackStrategy's parameter set, which is
structurally incompatible with this strategy's own -- session_start/
stop_type/trailing_type/size_method/etc. have no NAS100 equivalent) --
same pattern (load window, run_backtest, full stats, equity plot), kept
as a separate small file rather than overloading one script with two
incompatible argument schemas.

Single-timeframe strategy (required_timeframes=[]) -- clock_tf defaults
to M5, matching the source's own "adapted ... on 5-min bars".

Usage:
    python -m quant_research.cli.run_holygrail_backtest \\
        --symbol NQ.c.0 --dataset-version "GLBX.MDP3_continuous_ohlcv-1m" --clock-tf M5 \\
        --from 2021-01-01 --to 2026-08-12 --starting-balance 100000
"""
from __future__ import annotations

import argparse
import json
import sys
from dataclasses import asdict, fields
from datetime import datetime
from pathlib import Path

if sys.stdout.encoding and sys.stdout.encoding.lower() != "utf-8":
    sys.stdout.reconfigure(encoding="utf-8")
    sys.stderr.reconfigure(encoding="utf-8")

from quant_research.config.symbols import futures_spec
from quant_research.core.backtest_engine import RunConfig, run_backtest
from quant_research.core.fills import SameBarTieBreak
from quant_research.core.performance import compute_stats
from quant_research.core.timeframe import Timeframe
from quant_research.optimization.data_window import load_fold_window
from quant_research.reporting.equity_plots import plot_equity_curve
from quant_research.strategies.vwap_holygrail import VWAPHolyGrailStrategy

OUT_DIR = Path(__file__).resolve().parents[1] / "runs" / "single_backtest"


def main() -> None:
    p = argparse.ArgumentParser(description="Single fixed-parameter backtest of VWAPHolyGrailStrategy.")
    p.add_argument("--symbol", required=True)
    p.add_argument("--dataset-version", required=True)
    p.add_argument("--clock-tf", default="M5", choices=["M1", "M5", "M15"])
    p.add_argument("--from", dest="date_from", required=True)
    p.add_argument("--to", dest="date_to", required=True)

    p.add_argument("--session-start", default="09:30")
    p.add_argument("--session-end", default="16:00")
    p.add_argument("--session-timezone", default="America/New_York")
    p.add_argument("--entry-delay-min", type=int, default=5)
    p.add_argument("--exit-before-close-min", type=int, default=10)

    p.add_argument("--allow-short", action="store_true", default=True)
    p.add_argument("--vwap-buffer-bps", type=float, default=15.0)

    p.add_argument("--stop-type", default="none", choices=["none", "fixed_pct", "atr"])
    p.add_argument("--stop-pct", type=float, default=0.5)
    p.add_argument("--stop-atr-mult", type=float, default=1.5)

    p.add_argument("--trailing-type", default="none", choices=["none", "fixed_pct", "atr"])
    p.add_argument("--trailing-pct", type=float, default=0.3)
    p.add_argument("--trailing-atr-mult", type=float, default=2.0)
    p.add_argument("--trailing-activate-atr", type=float, default=1.0)

    p.add_argument("--size-method", default="risk_pct", choices=["full_equity", "risk_pct", "fixed"])
    p.add_argument("--equity-pct", type=float, default=1.0)
    p.add_argument("--risk-per-trade-pct", type=float, default=1.0)
    p.add_argument("--fixed-contracts", type=int, default=1)

    p.add_argument("--max-daily-flips", type=int, default=2)

    p.add_argument("--starting-balance", type=float, default=100_000.0)
    p.add_argument("--name", default="holygrail_backtest")
    args = p.parse_args()

    spec = futures_spec(args.symbol)
    clock_tf = Timeframe(args.clock_tf)

    data = load_fold_window(VWAPHolyGrailStrategy, args.symbol, args.dataset_version, clock_tf,
                             args.date_from, args.date_to)
    if data is None:
        raise SystemExit(f"No cached data for {args.symbol} @ {args.dataset_version} over "
                          f"{args.date_from} -> {args.date_to}")

    params = {
        "session_start": args.session_start,
        "session_end": args.session_end,
        "session_timezone": args.session_timezone,
        "entry_delay_min": args.entry_delay_min,
        "exit_before_close_min": args.exit_before_close_min,
        "allow_short": args.allow_short,
        "vwap_buffer_bps": args.vwap_buffer_bps,
        "stop_type": args.stop_type,
        "stop_pct": args.stop_pct,
        "stop_atr_mult": args.stop_atr_mult,
        "trailing_type": args.trailing_type,
        "trailing_pct": args.trailing_pct,
        "trailing_atr_mult": args.trailing_atr_mult,
        "trailing_activate_atr": args.trailing_activate_atr,
        "size_method": args.size_method,
        "equity_pct": args.equity_pct,
        "risk_per_trade_pct": args.risk_per_trade_pct,
        "fixed_contracts": args.fixed_contracts,
        "max_daily_flips": args.max_daily_flips,
    }

    print(f"=== Holy Grail backtest: {args.symbol} [{args.clock_tf}] {args.date_from} -> {args.date_to} ===")
    print(f"Bars loaded: {len(data.clock)}")
    print(f"Params: {params}")

    strategy = VWAPHolyGrailStrategy(params, spec)
    config = RunConfig(magic=20260813, starting_balance=args.starting_balance, tie_break=SameBarTieBreak.PESSIMISTIC)
    result = run_backtest(strategy, data, spec, config)
    stats = compute_stats(result, args.starting_balance)

    print(f"\n=== Results ===")
    for f in fields(stats):
        print(f"  {f.name}: {getattr(stats, f.name)}")

    OUT_DIR.mkdir(parents=True, exist_ok=True)
    stamp = datetime.now().strftime("%Y%m%d_%H%M%S")
    stats_path = OUT_DIR / f"{args.name}_{stamp}_stats.json"
    stats_path.write_text(json.dumps({"params": params, "stats": asdict(stats)}, indent=2, default=str), encoding="utf-8")
    print(f"\nStats written to {stats_path}")

    plot_path = plot_equity_curve(result, f"{args.symbol} {args.date_from} -> {args.date_to} (Holy Grail VWAP)",
                                   OUT_DIR / f"{args.name}_{stamp}_equity.png")
    print(f"Equity curve written to {plot_path}")


if __name__ == "__main__":
    main()
