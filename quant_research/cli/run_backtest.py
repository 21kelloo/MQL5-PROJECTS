"""CLI: run a single backtest of NAS100VWAPPullbackStrategy against
cached data (see run_download.py).

Usage:
    python -m quant_research.cli.run_backtest --symbol NAS100 --from 2024-01-01 --to 2024-06-01
"""
from __future__ import annotations

import argparse
import json
import sys
from dataclasses import asdict
from datetime import datetime
from pathlib import Path

if sys.stdout.encoding and sys.stdout.encoding.lower() != "utf-8":
    sys.stdout.reconfigure(encoding="utf-8")
    sys.stderr.reconfigure(encoding="utf-8")

from quant_research.config.symbols import spec_from_mt5
from quant_research.core.backtest_engine import RunConfig, run_backtest
from quant_research.core.bar_data import MultiTimeframeData, NativeSeries
from quant_research.core.performance import compute_stats
from quant_research.core.timeframe import Timeframe
from quant_research.data import cache, mt5_downloader
from quant_research.reporting.equity_plots import plot_equity_curve
from quant_research.strategies.nas100_vwap_pullback import NAS100VWAPPullbackStrategy

OUT_DIR = Path(__file__).resolve().parents[1] / "runs"


def _slice_series(series: NativeSeries, date_from, date_to) -> NativeSeries:
    import numpy as np
    mask = (series.time >= np.datetime64(date_from)) & (series.time < np.datetime64(date_to))
    return NativeSeries(
        series.timeframe, series.time[mask], series.open[mask], series.high[mask],
        series.low[mask], series.close[mask], series.volume[mask], series.spread[mask],
    )


def main() -> None:
    parser = argparse.ArgumentParser(description="Run a single NAS100 VWAP Pullback backtest against cached data.")
    parser.add_argument("--symbol", default="NAS100")
    parser.add_argument("--from", dest="date_from", required=True, help="YYYY-MM-DD")
    parser.add_argument("--to", dest="date_to", required=True, help="YYYY-MM-DD")
    parser.add_argument("--params", default=None, help="path to a JSON file of strategy param overrides")
    parser.add_argument("--starting-balance", type=float, default=10_000.0)
    parser.add_argument("--mt5-path", default=None)
    parser.add_argument("--login", type=int, default=None)
    parser.add_argument("--password", default=None)
    parser.add_argument("--server", default=None)
    args = parser.parse_args()

    mt5 = mt5_downloader.connect(login=args.login, password=args.password, server=args.server, path=args.mt5_path)
    try:
        spec = spec_from_mt5(args.symbol, mt5)
    finally:
        mt5_downloader.shutdown(mt5)

    required = [Timeframe.M1] + list(NAS100VWAPPullbackStrategy.required_timeframes)
    series = {}
    for tf in required:
        s = cache.load_series(args.symbol, tf, spec.spec_version)
        if s is None:
            raise SystemExit(
                f"No cached {tf.value} data for {args.symbol} @ spec_version={spec.spec_version}. "
                f"Run: python -m quant_research.cli.run_download --symbol {args.symbol} "
                f"--from {args.date_from} --to {args.date_to}"
            )
        series[tf] = _slice_series(s, args.date_from, args.date_to)

    m1 = series.pop(Timeframe.M1)
    data = MultiTimeframeData(m1, series)

    params = {}
    if args.params:
        params = json.loads(Path(args.params).read_text())

    strategy = NAS100VWAPPullbackStrategy(params, spec)
    config = RunConfig(magic=20260808, starting_balance=args.starting_balance)
    result = run_backtest(strategy, data, spec, config)
    stats = compute_stats(result, args.starting_balance)

    print(f"\n=== {args.symbol} {args.date_from} -> {args.date_to} ===")
    print(f"Trades: {stats.total_trades}  (W {stats.wins} / L {stats.losses}, win rate {stats.win_rate:.1f}%)")
    print(f"Net profit: {stats.net_profit:.2f}  Profit factor: {stats.profit_factor:.2f}  "
          f"Expectancy/trade: {stats.expectancy:.2f}")
    print(f"Max drawdown: {stats.max_drawdown:.2f} ({stats.max_drawdown_pct:.2f}%)")
    print(f"Sharpe: {stats.sharpe:.2f}  Sortino: {stats.sortino:.2f}  Calmar: {stats.calmar:.2f}  "
          f"CAGR: {stats.cagr:.2f}%")
    print(f"Same-bar SL/TP conflicts: {stats.same_bar_sl_tp_conflicts}")

    OUT_DIR.mkdir(parents=True, exist_ok=True)
    stamp = datetime.now().strftime("%Y%m%d_%H%M%S")
    stats_path = OUT_DIR / f"backtest_{stamp}_stats.json"
    stats_path.write_text(json.dumps(asdict(stats), indent=2, default=str))
    print(f"\nStats written to {stats_path}")

    plot_path = plot_equity_curve(result, f"{args.symbol} {args.date_from} -> {args.date_to}",
                                   OUT_DIR / f"backtest_{stamp}_equity.png")
    print(f"Equity curve written to {plot_path}")


if __name__ == "__main__":
    main()
