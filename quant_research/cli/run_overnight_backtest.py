"""CLI: a single, fixed-parameter backtest for OvernightDriftStrategy
against cached provider data -- the Overnight Drift analogue of
run_orb_backtest.py. Same reuse: cache/window-loading (load_fold_window),
the unmodified run_backtest() engine, compute_stats(), plot_equity_curve().

Usage:
    python -m quant_research.cli.run_overnight_backtest \\
        --symbol NQ.c.0 --dataset-version "GLBX.MDP3_continuous_ohlcv-1m" \\
        --from 2020-01-01 --to 2026-08-12 \\
        --entry-time 17:05 --exit-time 03:00 \\
        --lot-mode FIXED_LOTS --fixed-lots 1 --starting-balance 100000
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
from quant_research.strategies.overnight_drift import OvernightDriftStrategy

OUT_DIR = Path(__file__).resolve().parents[1] / "runs" / "overnight_single_backtest"


def main() -> None:
    p = argparse.ArgumentParser(description="Single fixed-parameter Overnight Drift backtest against cached provider data.")
    p.add_argument("--symbol", required=True)
    p.add_argument("--dataset-version", required=True)
    p.add_argument("--from", dest="date_from", required=True)
    p.add_argument("--to", dest="date_to", required=True)

    p.add_argument("--session-timezone", default="America/New_York")
    p.add_argument("--entry-time", default="17:05")
    p.add_argument("--exit-time", default="03:00")
    p.add_argument("--no-vwap-filter", action="store_true", default=False,
                    help="Disable the VWAP confirmation and reproduce the ORIGINAL EA's unconditional "
                         "first-30-minutes entry instead (VWAP filter is ON by default).")
    p.add_argument("--use-red-day-filter", action="store_true", default=False)
    p.add_argument("--rth-start", default="09:30")
    p.add_argument("--rth-end", default="16:00")

    p.add_argument("--sl-tp-mode", default="POINTS", choices=["POINTS", "PERCENT"])
    p.add_argument("--stop-loss-points", type=int, default=0)
    p.add_argument("--take-profit-points", type=int, default=0)
    p.add_argument("--stop-loss-pct", type=float, default=1.0, help="Used only when --sl-tp-mode PERCENT (e.g. 1.0 = 1%% of entry price).")
    p.add_argument("--take-profit-pct", type=float, default=1.5, help="Used only when --sl-tp-mode PERCENT (e.g. 1.5 = 1.5%% of entry price).")
    p.add_argument("--fixed-sizing-reference-points", type=int, default=100)

    p.add_argument("--starting-balance", type=float, default=100_000.0)
    p.add_argument("--lot-mode", default="FIXED_LOTS", choices=["FIXED_LOTS", "FIXED_DOLLARS", "PERCENT_EQUITY"])
    p.add_argument("--fixed-lots", type=float, default=1.0)
    p.add_argument("--fixed-dollar-risk", type=float, default=None)
    p.add_argument("--risk-percent", type=float, default=None)

    p.add_argument("--name", default="overnight_single_backtest")
    args = p.parse_args()

    spec = futures_spec(args.symbol)
    clock_tf = Timeframe.M1

    data = load_fold_window(OvernightDriftStrategy, args.symbol, args.dataset_version, clock_tf,
                             args.date_from, args.date_to)
    if data is None:
        raise SystemExit(f"No cached data for {args.symbol} @ {args.dataset_version} over "
                          f"{args.date_from} -> {args.date_to}")

    params = {
        "session_timezone": args.session_timezone,
        "entry_time": args.entry_time,
        "exit_time": args.exit_time,
        "use_vwap_filter": not args.no_vwap_filter,
        "use_red_day_filter": args.use_red_day_filter,
        "rth_start": args.rth_start,
        "rth_end": args.rth_end,
        "sl_tp_mode": args.sl_tp_mode,
        "stop_loss_points": args.stop_loss_points,
        "take_profit_points": args.take_profit_points,
        "stop_loss_pct": args.stop_loss_pct,
        "take_profit_pct": args.take_profit_pct,
        "fixed_sizing_reference_points": args.fixed_sizing_reference_points,
        "lot_mode": args.lot_mode,
        "fixed_lots": args.fixed_lots,
    }
    if args.fixed_dollar_risk is not None:
        params["fixed_dollar_risk"] = args.fixed_dollar_risk
    if args.risk_percent is not None:
        params["risk_percent"] = args.risk_percent

    print(f"=== Overnight Drift single backtest: {args.symbol} [M1 clock] {args.date_from} -> {args.date_to} ===")
    print(f"Bars loaded (M1 clock): {len(data.clock)}")
    print(f"Params: {params}")

    strategy = OvernightDriftStrategy(params, spec)
    config = RunConfig(magic=20260817, starting_balance=args.starting_balance, tie_break=SameBarTieBreak.PESSIMISTIC)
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

    plot_path = plot_equity_curve(result, f"Overnight Drift {args.symbol} {args.date_from} -> {args.date_to} "
                                          f"(entry {args.entry_time}, exit {args.exit_time})",
                                   OUT_DIR / f"{args.name}_{stamp}_equity.png")
    print(f"Equity curve written to {plot_path}")


if __name__ == "__main__":
    main()
