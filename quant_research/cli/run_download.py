"""CLI: download and cache historical bars for a symbol.

Usage:
    python -m quant_research.cli.run_download --symbol USTEC --from 2024-01-01 --to 2026-08-01
    python -m quant_research.cli.run_download --symbol USTEC --max-history --from 2020-01-01
"""
from __future__ import annotations

import argparse
import sys
from datetime import datetime

if sys.stdout.encoding and sys.stdout.encoding.lower() != "utf-8":
    # This repo lives under a non-ASCII OneDrive path; Windows' default
    # console codepage (cp1252) cannot print it, so force UTF-8 output.
    sys.stdout.reconfigure(encoding="utf-8")
    sys.stderr.reconfigure(encoding="utf-8")

from quant_research.config.symbols import spec_from_mt5
from quant_research.core.timeframe import Timeframe
from quant_research.data import cache, mt5_downloader


def main() -> None:
    parser = argparse.ArgumentParser(description="Download and cache historical bars from MT5.")
    parser.add_argument("--symbol", default="NAS100")
    parser.add_argument("--from", dest="date_from", required=True, help="YYYY-MM-DD")
    parser.add_argument("--to", dest="date_to", default=None,
                         help="YYYY-MM-DD (default: today; ignored with --max-history, which always runs to now)")
    parser.add_argument("--max-history", action="store_true",
                         help="Attempt --from as the requested start; if the broker can't go back that far, "
                              "auto-detect and use the earliest available date instead, per timeframe.")
    parser.add_argument("--timeframes", nargs="+", default=["M1", "M5", "M15"])
    parser.add_argument("--mt5-path", default=None, help="Path to terminal64.exe, if not the default install")
    parser.add_argument("--login", type=int, default=None)
    parser.add_argument("--password", default=None)
    parser.add_argument("--server", default=None)
    args = parser.parse_args()

    mt5 = mt5_downloader.connect(login=args.login, password=args.password, server=args.server, path=args.mt5_path)
    try:
        spec = spec_from_mt5(args.symbol, mt5)
        print(f"Symbol spec ({args.symbol}): digits={spec.digits} point={spec.point} "
              f"tick_size={spec.tick_size} tick_value={spec.tick_value} "
              f"volume_step={spec.volume_step} [{spec.volume_min}, {spec.volume_max}]")
        print(f"spec_version = {spec.spec_version}  (this is the cache key for run_backtest.py)")

        date_from = datetime.strptime(args.date_from, "%Y-%m-%d")
        date_to = datetime.strptime(args.date_to, "%Y-%m-%d") if args.date_to else datetime.now()
        tfs = [Timeframe(t) for t in args.timeframes]

        if args.max_history:
            print(f"\nMax-history mode: requesting from {date_from.date()}, will fall back per-timeframe "
                  f"to the earliest date actually available if the broker can't go back that far.\n")
            results = mt5_downloader.download_max_history_multi_timeframe(args.symbol, tfs, date_from, date_to, mt5)

            print("=" * 70)
            print("DOWNLOAD REPORT")
            print("=" * 70)
            for tf in tfs:
                r = results[tf]
                status = "as requested" if not r.earliest_date.truncated else "TRUNCATED (see diagnosis below)"
                print(f"\n{tf.value}: earliest available = {r.earliest_date.earliest_found}  [{status}]"
                      f"  ({r.earliest_date.probe_calls} probe calls)")
                print(f"  latest bar = {r.series.time[-1]}")
                print(f"  total bars = {len(r.series)}")

                validation = cache.validate_series(r.series)
                print(f"  duplicates={validation.duplicate_timestamps} non_monotonic={validation.non_monotonic} "
                      f"nan={validation.nan_bars} zero_volume={validation.zero_volume_bars} "
                      f"unexplained_gaps={len(validation.unexplained_gaps)}")
                for g in validation.unexplained_gaps[:5]:
                    print(f"    gap: {g[0]} -> {g[1]}  (~{g[2]:.1f} missing bars)")
                if len(validation.unexplained_gaps) > 5:
                    print(f"    ... and {len(validation.unexplained_gaps) - 5} more")

                path = cache.save_series(r.series, args.symbol, spec.spec_version)
                print(f"  cached -> {path}")

            print("\n" + "-" * 70)
            print(mt5_downloader.explain_truncation(results, date_from, mt5))
            print("-" * 70)

            latest_overall = max(results[tf].series.time[-1] for tf in tfs)
            earliest_overall_per_tf = {tf.value: str(results[tf].earliest_date.earliest_found) for tf in tfs}
            print(f"\nSummary: latest available date across all timeframes = {latest_overall}")
            print(f"Earliest available per timeframe: {earliest_overall_per_tf}")

        else:
            for tf in tfs:
                series = mt5_downloader.download_bars(args.symbol, tf, date_from, date_to, mt5)
                report = cache.validate_series(series)
                print(f"\n{tf.value}: {report.n_bars} bars  duplicates={report.duplicate_timestamps} "
                      f"non_monotonic={report.non_monotonic} nan={report.nan_bars} "
                      f"zero_volume={report.zero_volume_bars} unexplained_gaps={len(report.unexplained_gaps)}")
                for g in report.unexplained_gaps[:10]:
                    print(f"  gap: {g[0]} -> {g[1]}  (~{g[2]:.1f} missing bars)")
                if len(report.unexplained_gaps) > 10:
                    print(f"  ... and {len(report.unexplained_gaps) - 10} more")

                path = cache.save_series(series, args.symbol, spec.spec_version)
                print(f"  cached -> {path}")
    finally:
        mt5_downloader.shutdown(mt5)


if __name__ == "__main__":
    main()
