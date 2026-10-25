"""CLI: a single, fixed-parameter backtest for ORBScalperStrategy
against cached provider data -- the ORB analogue of
run_provider_backtest.py (which is nas100_vwap_pullback-specific).
Same reuse: cache/window-loading (load_fold_window, which loads M1 plus
every timeframe ORBScalperStrategy.required_timeframes declares), the
unmodified run_backtest() engine, compute_stats(), plot_equity_curve().

Usage:
    python -m quant_research.cli.run_orb_backtest \\
        --symbol NQ.c.0 --dataset-version "GLBX.MDP3_continuous_ohlcv-1m" \\
        --from 2020-01-01 --to 2026-08-12 \\
        --breakout-timeframe M5 --or-duration-minutes 15 \\
        --sl-mode fixed_points --fixed-sl-points 40 --tp-mode risk_reward --tp-risk-reward 1.5 \\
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
from quant_research.strategies.orb_scalper import ORBScalperStrategy

OUT_DIR = Path(__file__).resolve().parents[1] / "runs" / "orb_single_backtest"


def main() -> None:
    p = argparse.ArgumentParser(description="Single fixed-parameter ORB backtest against cached provider data.")
    p.add_argument("--symbol", required=True)
    p.add_argument("--dataset-version", required=True)
    p.add_argument("--from", dest="date_from", required=True)
    p.add_argument("--to", dest="date_to", required=True)

    p.add_argument("--breakout-timeframe", default="M5", choices=["M1", "M5", "M15", "M30"])
    p.add_argument("--or-start-time", default="09:30")
    p.add_argument("--or-duration-minutes", type=int, default=15)
    p.add_argument("--last-entry-time", default="15:30")
    p.add_argument("--force-close-time", default="15:55")
    p.add_argument("--session-timezone", default="America/New_York")

    p.add_argument("--direction-mode", default="both", choices=["both", "long", "short"])
    p.add_argument("--breakout-trigger-mode", default="close", choices=["close", "touch", "next_bar_confirm"])

    p.add_argument("--sl-mode", default="fixed_points", choices=["fixed_points", "range_edge", "breakout_candle"])
    p.add_argument("--fixed-sl-points", type=float, default=40.0)
    p.add_argument("--sl-buffer-points", type=float, default=0.0)
    p.add_argument("--tp-mode", default="risk_reward", choices=["fixed_points", "risk_reward"])
    p.add_argument("--fixed-tp-points", type=float, default=80.0)
    p.add_argument("--tp-risk-reward", type=float, default=1.5)

    p.add_argument("--max-trades-per-day", type=int, default=1)
    p.add_argument("--max-trades-per-direction-per-day", type=int, default=0)
    p.add_argument("--max-losses-per-day", type=int, default=2)

    p.add_argument("--starting-balance", type=float, default=100_000.0)
    p.add_argument("--lot-mode", default="FIXED_LOTS", choices=["FIXED_LOTS", "FIXED_DOLLARS", "PERCENT_EQUITY"])
    p.add_argument("--fixed-lots", type=float, default=1.0)
    p.add_argument("--fixed-dollar-risk", type=float, default=None)
    p.add_argument("--risk-percent", type=float, default=None)

    p.add_argument("--name", default="orb_single_backtest")
    args = p.parse_args()

    spec = futures_spec(args.symbol)
    clock_tf = Timeframe.M1

    data = load_fold_window(ORBScalperStrategy, args.symbol, args.dataset_version, clock_tf,
                             args.date_from, args.date_to)
    if data is None:
        raise SystemExit(f"No cached data for {args.symbol} @ {args.dataset_version} over "
                          f"{args.date_from} -> {args.date_to} (needs M1 plus every one of "
                          f"ORBScalperStrategy.required_timeframes cached -- see "
                          f"cli/run_orb_backtest.py's module docstring).")

    params = {
        "breakout_timeframe": args.breakout_timeframe,
        "or_start_time": args.or_start_time,
        "or_duration_minutes": args.or_duration_minutes,
        "last_entry_time": args.last_entry_time,
        "force_close_time": args.force_close_time,
        "session_timezone": args.session_timezone,
        "direction_mode": args.direction_mode,
        "breakout_trigger_mode": args.breakout_trigger_mode,
        "sl_mode": args.sl_mode,
        "fixed_sl_points": args.fixed_sl_points,
        "sl_buffer_points": args.sl_buffer_points,
        "tp_mode": args.tp_mode,
        "fixed_tp_points": args.fixed_tp_points,
        "tp_risk_reward": args.tp_risk_reward,
        "max_trades_per_day": args.max_trades_per_day,
        "max_trades_per_direction_per_day": args.max_trades_per_direction_per_day,
        "max_losses_per_day": args.max_losses_per_day,
        "lot_mode": args.lot_mode,
        "fixed_lots": args.fixed_lots,
    }
    if args.fixed_dollar_risk is not None:
        params["fixed_dollar_risk"] = args.fixed_dollar_risk
    if args.risk_percent is not None:
        params["risk_percent"] = args.risk_percent

    print(f"=== ORB single backtest: {args.symbol} [M1 clock, {args.breakout_timeframe} breakout] "
          f"{args.date_from} -> {args.date_to} ===")
    print(f"Bars loaded (M1 clock): {len(data.clock)}")
    print(f"Params: {params}")

    strategy = ORBScalperStrategy(params, spec)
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

    plot_path = plot_equity_curve(result, f"ORB {args.symbol} {args.date_from} -> {args.date_to} "
                                          f"({args.breakout_timeframe}, SL{args.fixed_sl_points})",
                                   OUT_DIR / f"{args.name}_{stamp}_equity.png")
    print(f"Equity curve written to {plot_path}")


if __name__ == "__main__":
    main()
