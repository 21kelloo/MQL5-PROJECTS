"""CLI: a single, fixed-parameter backtest against ANY cached
DataProvider data (Databento, CSV, ...) -- the provider-agnostic
counterpart to run_backtest.py (which is MT5-only). No Optuna, no
folds; just one run_backtest() call over the full requested range with
the exact parameters given, plus the complete performance-stats report
and an equity/drawdown plot. Reuses the same cache/window-loading and
strategy code as everything else in the framework -- no new backtest
logic.

Usage:
    python -m quant_research.cli.run_provider_backtest \\
        --symbol NQ.c.0 --dataset-version "GLBX.MDP3_continuous_ohlcv-1m" --clock-tf M1 \\
        --from 2020-01-01 --to 2026-08-12 \\
        --stop-loss-points 80 --long-tp-points 40 --short-tp-points 50 \\
        --trend-threshold-pct 0.1 --max-trades-per-day 4 --max-losses-per-day 2 \\
        --lot-mode FIXED_DOLLARS --fixed-dollar-risk 2000 --starting-balance 100000 \\
        --session-timezone America/New_York --market-open 09:30 --no-trade-before 10:30 \\
        --last-entry 15:30 --force-close 15:55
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
from quant_research.strategies.nas100_vwap_pullback import NAS100VWAPPullbackStrategy

OUT_DIR = Path(__file__).resolve().parents[1] / "runs" / "single_backtest"


def main() -> None:
    p = argparse.ArgumentParser(description="Single fixed-parameter backtest against cached provider data.")
    p.add_argument("--symbol", required=True)
    p.add_argument("--dataset-version", required=True)
    p.add_argument("--clock-tf", default="M1", choices=["M1", "M5", "M15"])
    p.add_argument("--from", dest="date_from", required=True)
    p.add_argument("--to", dest="date_to", required=True)

    p.add_argument("--stop-loss-points", type=float, required=True)
    p.add_argument("--long-tp-points", type=float, required=True)
    p.add_argument("--short-tp-points", type=float, required=True)
    p.add_argument("--trend-threshold-pct", type=float, required=True)
    p.add_argument("--max-trades-per-day", type=int, required=True)
    p.add_argument("--max-losses-per-day", type=int, required=True)
    p.add_argument("--use-trend-filter", action="store_true", default=True)
    p.add_argument("--consecutive-loss-reset", action="store_true", default=False,
                    help="count max-losses-per-day as CONSECUTIVE losses (a win resets the counter) "
                         "instead of the EA's original cumulative total-losses-per-day")

    p.add_argument("--starting-balance", type=float, default=100_000.0)
    p.add_argument("--lot-mode", default="FIXED_DOLLARS", choices=["FIXED_LOTS", "FIXED_DOLLARS", "PERCENT_EQUITY"])
    p.add_argument("--fixed-dollar-risk", type=float, default=2000.0)
    p.add_argument("--risk-percent", type=float, default=None)
    p.add_argument("--fixed-lots", type=float, default=None)

    p.add_argument("--session-timezone", default="America/New_York")
    p.add_argument("--market-open", default="09:30")
    p.add_argument("--no-trade-before", default="10:30")
    p.add_argument("--last-entry", default="15:30")
    p.add_argument("--force-close", default="15:55")

    p.add_argument("--name", default="single_backtest")
    args = p.parse_args()

    spec = futures_spec(args.symbol)
    clock_tf = Timeframe(args.clock_tf)

    data = load_fold_window(NAS100VWAPPullbackStrategy, args.symbol, args.dataset_version, clock_tf,
                             args.date_from, args.date_to)
    if data is None:
        raise SystemExit(f"No cached data for {args.symbol} @ {args.dataset_version} over "
                          f"{args.date_from} -> {args.date_to}")

    params = {
        "stop_loss_points": args.stop_loss_points,
        "long_take_profit_points": args.long_tp_points,
        "short_take_profit_points": args.short_tp_points,
        "trend_threshold_pct": args.trend_threshold_pct,
        "max_trades_per_day": args.max_trades_per_day,
        "max_losses_per_day": args.max_losses_per_day,
        "use_trend_filter": args.use_trend_filter,
        "consecutive_loss_reset": args.consecutive_loss_reset,
        "lot_mode": args.lot_mode,
        "session_timezone": args.session_timezone,
        "market_open_time": args.market_open,
        "no_trade_before_time": args.no_trade_before,
        "last_entry_time": args.last_entry,
        "force_close_time": args.force_close,
    }
    if args.fixed_dollar_risk is not None:
        params["fixed_dollar_risk"] = args.fixed_dollar_risk
    if args.risk_percent is not None:
        params["risk_percent"] = args.risk_percent
    if args.fixed_lots is not None:
        params["fixed_lots"] = args.fixed_lots

    print(f"=== Single backtest: {args.symbol} [{args.clock_tf}] {args.date_from} -> {args.date_to} ===")
    print(f"Bars loaded: {len(data.clock)}")
    print(f"Params: {params}")

    strategy = NAS100VWAPPullbackStrategy(params, spec)
    config = RunConfig(magic=20260808, starting_balance=args.starting_balance, tie_break=SameBarTieBreak.PESSIMISTIC)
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

    plot_path = plot_equity_curve(result, f"{args.symbol} {args.date_from} -> {args.date_to} "
                                          f"(SL{args.stop_loss_points}/BuyTP{args.long_tp_points}/"
                                          f"SellTP{args.short_tp_points})",
                                   OUT_DIR / f"{args.name}_{stamp}_equity.png")
    print(f"Equity curve written to {plot_path}")


if __name__ == "__main__":
    main()
