"""CLI: Layer 2 parity check -- compares an MT5 Strategy Tester report
against the Python engine over the same symbol/date range/params.

Usage:
    python -m quant_research.cli.run_parity --report path\to\report.htm \
        --symbol USTEC --from 2026-06-01 --to 2026-08-10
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
from quant_research.core.backtest_engine import RunConfig, run_backtest
from quant_research.core.bar_data import MultiTimeframeData, NativeSeries
from quant_research.core.timeframe import Timeframe
from quant_research.data import cache, mt5_downloader
from quant_research.parity.compare import compare_trades
from quant_research.parity.mt5_report_parser import parse_report
from quant_research.strategies.nas100_vwap_pullback import NAS100VWAPPullbackStrategy


def _slice_series(series: NativeSeries, date_from, date_to) -> NativeSeries:
    import numpy as np
    mask = (series.time >= np.datetime64(date_from)) & (series.time < np.datetime64(date_to))
    return NativeSeries(
        series.timeframe, series.time[mask], series.open[mask], series.high[mask],
        series.low[mask], series.close[mask], series.volume[mask], series.spread[mask],
    )


def main() -> None:
    parser = argparse.ArgumentParser(description="Compare an MT5 Tester report against the Python engine.")
    parser.add_argument("--report", required=True, help="Path to the MT5 .htm/.xml tester report")
    parser.add_argument("--symbol", default="USTEC")
    parser.add_argument("--from", dest="date_from", required=True, help="YYYY-MM-DD")
    parser.add_argument("--to", dest="date_to", required=True, help="YYYY-MM-DD")
    parser.add_argument("--params", default=None, help="path to a JSON file of strategy param overrides")
    parser.add_argument("--starting-balance", type=float, default=10_000.0)
    parser.add_argument("--time-tolerance-min", type=float, default=30.0)
    parser.add_argument("--price-tolerance-points", type=float, default=5.0)
    parser.add_argument("--profit-tolerance-pct", type=float, default=20.0)
    args = parser.parse_args()

    print(f"Parsing MT5 report: {args.report}")
    mt5_trades = parse_report(args.report)
    print(f"  -> {len(mt5_trades)} round-turn trades found in the report")

    mt5 = mt5_downloader.connect()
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
                f"Run run_download.py first for --from {args.date_from} --to {args.date_to}."
            )
        series[tf] = _slice_series(s, args.date_from, args.date_to)
    m1 = series.pop(Timeframe.M1)
    data = MultiTimeframeData(m1, series)

    params = json.loads(Path(args.params).read_text()) if args.params else {}
    strategy = NAS100VWAPPullbackStrategy(params, spec)
    config = RunConfig(magic=20260808, starting_balance=args.starting_balance)
    result = run_backtest(strategy, data, spec, config)
    print(f"Python engine: {len(result.deals)} trades over the same range")

    import pandas as pd
    report = compare_trades(
        mt5_trades, result.deals,
        time_tolerance=pd.Timedelta(minutes=args.time_tolerance_min),
        price_tolerance_points=args.price_tolerance_points,
        profit_tolerance_pct=args.profit_tolerance_pct,
    )

    print()
    print(report.summary())


if __name__ == "__main__":
    main()
