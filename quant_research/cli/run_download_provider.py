"""CLI: provider-agnostic historical download (module 7) -- switching
between MT5 and Databento (and later CSV) is exactly the --provider
flag, nothing else changes. Goes through the SAME incremental,
cache-first orchestrator regardless of provider (data/
incremental_downloader.py), so "never download duplicate history" and
"resume interrupted downloads" apply uniformly.

Usage:
    python -m quant_research.cli.run_download_provider --provider databento \\
        --symbol NQ.c.0 --dataset GLBX.MDP3 --timeframes M1 M5 M15 \\
        --from 2010-01-01 --to 2026-08-11

    python -m quant_research.cli.run_download_provider --provider mt5 \\
        --symbol USTEC --timeframes M1 M5 M15 --from 2020-01-01 --to 2026-08-11
"""
from __future__ import annotations

import argparse
import sys
from datetime import datetime

if sys.stdout.encoding and sys.stdout.encoding.lower() != "utf-8":
    sys.stdout.reconfigure(encoding="utf-8")
    sys.stderr.reconfigure(encoding="utf-8")

from quant_research.core.timeframe import Timeframe
from quant_research.data import cache
from quant_research.data.incremental_downloader import download_incremental, download_incremental_multi_timeframe
from quant_research.data.provider_factory import create_provider
from quant_research.data.providers.databento_provider import DatabentoProvider


def main() -> None:
    parser = argparse.ArgumentParser(description="Provider-agnostic historical data download.")
    parser.add_argument("--provider", required=True, choices=["mt5", "databento", "csv"])
    parser.add_argument("--symbol", required=True, help="e.g. USTEC (mt5) or NQ.c.0 (databento)")
    parser.add_argument("--from", dest="date_from", required=True, help="YYYY-MM-DD")
    parser.add_argument("--to", dest="date_to", default=None, help="YYYY-MM-DD (default: now)")
    parser.add_argument("--timeframes", nargs="+", default=["M1", "M5", "M15"])
    parser.add_argument("--chunk-days", type=int, default=365)
    parser.add_argument("--skip-cost-check", action="store_true",
                         help="Databento only: skip the free pre-flight cost estimate")

    # Provider-specific passthrough config (module 7: only "provider" is required).
    parser.add_argument("--dataset", default="GLBX.MDP3", help="Databento dataset")
    parser.add_argument("--stype-in", default="continuous", help="Databento symbology type")
    parser.add_argument("--api-key", default=None, help="Databento API key (default: DATABENTO_API_KEY env var)")
    parser.add_argument("--mt5-login", type=int, default=None)
    parser.add_argument("--mt5-password", default=None)
    parser.add_argument("--mt5-server", default=None)
    parser.add_argument("--mt5-path", default=None)
    parser.add_argument("--csv-root", default=None)
    args = parser.parse_args()

    provider_config = {"provider": args.provider}
    if args.provider == "databento":
        provider_config.update(dataset=args.dataset, stype_in=args.stype_in, api_key=args.api_key)
    elif args.provider == "mt5":
        provider_config.update(login=args.mt5_login, password=args.mt5_password,
                                server=args.mt5_server, path=args.mt5_path)
    elif args.provider == "csv":
        provider_config.update(root=args.csv_root)

    provider = create_provider(provider_config)
    date_from = datetime.strptime(args.date_from, "%Y-%m-%d")
    date_to = datetime.strptime(args.date_to, "%Y-%m-%d") if args.date_to else datetime.now()
    tfs = [Timeframe(t) for t in args.timeframes]

    try:
        if isinstance(provider, DatabentoProvider) and not args.skip_cost_check:
            try:
                cost = provider.estimate_cost(args.symbol, Timeframe.M1, date_from, date_to)
                print(f"Databento estimated cost for {args.symbol} {date_from.date()} -> {date_to.date()} "
                      f"(native ohlcv-1m, all coarser timeframes resampled from this for free): "
                      f"${cost:.4f}")
            except Exception as e:
                print(f"(cost estimate unavailable: {e})")

        info = provider.symbol_info(args.symbol)

        if isinstance(provider, DatabentoProvider):
            # Databento only offers ohlcv-1s/1m/1h/1d natively -- fetch
            # M1 exactly once, derive every other requested timeframe
            # from the cached M1 series locally (zero extra API cost).
            def _progress(chunk_from, chunk_to, n_bars):
                print(f"  [M1] fetched {chunk_from.date()} -> {chunk_to.date()}: {n_bars} bars")

            reports = download_incremental_multi_timeframe(
                provider, args.symbol, tfs, date_from, date_to, base_tf=Timeframe.M1,
                dataset_version=info.dataset_version, chunk_days=args.chunk_days, on_progress=_progress,
            )
        else:
            reports = {}
            for tf in tfs:
                def _progress(chunk_from, chunk_to, n_bars, _tf=tf):
                    print(f"  [{_tf.value}] fetched {chunk_from.date()} -> {chunk_to.date()}: {n_bars} bars")

                reports[tf] = download_incremental(
                    provider, args.symbol, tf, date_from, date_to,
                    dataset_version=info.dataset_version, chunk_days=args.chunk_days, on_progress=_progress,
                )

        for tf in tfs:
            report = reports[tf]
            print(f"\n{tf.value} [{provider.name}] {args.symbol}:")
            if report.skipped_entirely:
                print(f"  Already fully cached -- 0 provider calls made. Total bars: {report.total_bars}")
            else:
                print(f"  Already cached: {report.already_cached_bars} bars")
                print(f"  Newly downloaded: {report.newly_downloaded_bars} bars ({report.chunks_fetched} chunk(s))")
                print(f"  Total after merge: {report.total_bars} bars")
                for g_from, g_to in report.gap_ranges_filled:
                    print(f"  Gap filled: {g_from.date()} -> {g_to.date()}")

            path = cache._cache_file(cache.DEFAULT_CACHE_DIR, args.symbol, tf, info.dataset_version)
            print(f"  Cached at: {path}")
    finally:
        provider.close()


if __name__ == "__main__":
    main()
