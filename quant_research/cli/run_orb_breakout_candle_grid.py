"""CLI: the "breakout-candle SL / quarter-R TP / capped-per-direction"
ORB variant requested 2026-08-18 -- NOT a sweep of the finalized Trial
39/16/6 family, a deliberately different variant of the same
ORBScalperStrategy engine:

  - sl_mode="breakout_candle": SL = the breakout/confirmation candle's
    OWN low (long) / high (short), not a fixed-points distance or the
    OR range edge.
  - tp_mode="risk_reward", tp_risk_reward=0.25: TP = 1/4 of the SL
    distance (needs no new code -- risk_reward already scales off
    sl_dist by any multiplier, including a fraction below 1.0).
  - max_trades_per_direction_per_day=2 (+ max_trades_per_day=4): at
    most 2 long entries AND at most 2 short entries per day, 4 total.
  - lot_mode="FIXED_LOTS", fixed_lots=1.0: exactly 1 NQ contract/trade.
  - Every other filter/trade-management knob left at its OFF/no-op
    default -- "same logic, simple as that" per the request: isolate
    the SL/TP/cap change's own effect rather than compounding it with
    the finalized trials' filter stack.

Grid: 2 OR durations (15/30 min) x 3 breakout timeframes (M5/M15/M30)
= 6 runs, all against the SAME NQ.c.0 2020-01-01 -> 2026-08-10 window
used for the finalized Trial 39/16/6 validation, for direct
comparability. required_timeframes is fixed (M5/M15/M30) regardless of
which breakout_timeframe is selected, so all 6 runs share one data
window -- each worker loads its own copy once and loops over its
assigned share (same ProcessPoolExecutor pattern as
run_orb_equity_curves.py).

Resumable by design (this grid was interrupted mid-run once already,
losing an unflushed in-progress combo): each combo's result is written
to disk (stats + daily equity) the moment it finishes, and a combo
whose output files already exist is loaded from disk instead of
re-simulated on the next invocation.

Usage:
    python -m quant_research.cli.run_orb_breakout_candle_grid
"""
from __future__ import annotations

import json
import sys
from concurrent.futures import ProcessPoolExecutor, as_completed
from dataclasses import asdict, fields
from pathlib import Path

if sys.stdout.encoding and sys.stdout.encoding.lower() != "utf-8":
    sys.stdout.reconfigure(encoding="utf-8")
    sys.stderr.reconfigure(encoding="utf-8")

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import pandas as pd

from quant_research.config.symbols import futures_spec
from quant_research.core.backtest_engine import RunConfig, run_backtest
from quant_research.core.fills import SameBarTieBreak
from quant_research.core.performance import compute_stats
from quant_research.core.timeframe import Timeframe
from quant_research.optimization.data_window import load_fold_window
from quant_research.reporting.equity_plots import plot_equity_curve
from quant_research.strategies.orb_scalper import ORBScalperStrategy

SYMBOL = "NQ.c.0"
DATASET_VERSION = "GLBX.MDP3_continuous_ohlcv-1m"
DATE_FROM = "2020-01-01"
DATE_TO = "2026-08-10"
STARTING_BALANCE = 100_000.0
N_WORKERS = 3

OUT_DIR = Path(__file__).resolve().parents[1] / "runs" / "orb_breakout_candle_grid"

BASE_PARAMS = {
    "session_timezone": "America/New_York",
    "or_start_time": "09:30",
    "last_entry_time": "15:30",
    "force_close_enabled": True,
    "force_close_time": "15:55",

    "direction_mode": "both",
    "breakout_trigger_mode": "close",
    "breakout_beyond_points": 0.0,

    "sl_mode": "breakout_candle",
    "sl_buffer_points": 0.0,
    "tp_mode": "risk_reward",
    "tp_risk_reward": 0.25,

    "max_trades_per_day": 4,
    "max_trades_per_direction_per_day": 2,
    "max_losses_per_day": 4,   # not a real cap here (== max_trades_per_day); direction cap is the actual control

    "lot_mode": "FIXED_LOTS",
    "fixed_lots": 1.0,

    "trade_comment": "ORB_BREAKOUT_CANDLE_SL",
}

OR_DURATIONS = [15, 30]
BREAKOUT_TFS = ["M5", "M15", "M30"]


def _label(or_dur: int, btf: str) -> str:
    return f"OR{or_dur}_BTF{btf}"


def _daily_resample(equity_curve) -> pd.Series:
    if not equity_curve:
        return pd.Series(dtype=float)
    df = pd.DataFrame({"time": [e.time for e in equity_curve], "equity": [e.equity for e in equity_curve]})
    df["time"] = pd.to_datetime(df["time"])
    return df.set_index("time").resample("1D").last().dropna()["equity"]


def _load_saved(label: str, or_dur: int, btf: str, params: dict) -> dict | None:
    stats_path = OUT_DIR / f"{label}_stats.json"
    eq_path = OUT_DIR / f"{label}_daily_equity.json"
    plot_path = OUT_DIR / f"{label}_equity.png"
    if not (stats_path.exists() and eq_path.exists() and plot_path.exists()):
        return None
    saved = json.loads(stats_path.read_text(encoding="utf-8"))
    eq_rows = json.loads(eq_path.read_text(encoding="utf-8"))
    return {"label": label, "or_duration": or_dur, "breakout_timeframe": btf,
            "params": params, "stats": saved["stats"], "plot": str(plot_path),
            "daily_equity": eq_rows}


def _run_one(label: str, or_dur: int, btf: str, params: dict) -> dict:
    """One combo, run in a worker process: load-if-cached, else simulate,
    write outputs to disk immediately, return a JSON-picklable result."""
    cached = _load_saved(label, or_dur, btf, params)
    if cached is not None:
        print(f"  [worker] {label}: loaded from disk (already computed)", flush=True)
        return cached

    spec = futures_spec(SYMBOL)
    data = load_fold_window(ORBScalperStrategy, SYMBOL, DATASET_VERSION, Timeframe.M1, DATE_FROM, DATE_TO)
    if data is None:
        raise SystemExit(f"No cached data for {SYMBOL} @ {DATASET_VERSION} over {DATE_FROM} -> {DATE_TO}.")

    strategy = ORBScalperStrategy(params, spec)
    config = RunConfig(magic=20260818, starting_balance=STARTING_BALANCE, tie_break=SameBarTieBreak.PESSIMISTIC)
    result = run_backtest(strategy, data, spec, config)
    stats = compute_stats(result, STARTING_BALANCE)
    eq_series = _daily_resample(result.equity_curve)
    eq_rows = [{"t": t.strftime("%Y-%m-%d"), "eq": round(float(v), 2)} for t, v in eq_series.items()]

    stats_path = OUT_DIR / f"{label}_stats.json"
    eq_path = OUT_DIR / f"{label}_daily_equity.json"
    plot_path = OUT_DIR / f"{label}_equity.png"
    stats_path.write_text(json.dumps({"params": params, "stats": asdict(stats)}, indent=2, default=str),
                           encoding="utf-8")
    eq_path.write_text(json.dumps(eq_rows, indent=2), encoding="utf-8")
    plot_equity_curve(result, f"ORB breakout-candle SL {SYMBOL} {label} ({DATE_FROM} -> {DATE_TO})", plot_path)

    print(f"  [worker] {label}: done -- trades={stats.total_trades} netP=${stats.net_profit:,.0f} "
          f"PF={stats.profit_factor:.2f}", flush=True)
    return {"label": label, "or_duration": or_dur, "breakout_timeframe": btf,
            "params": params, "stats": asdict(stats), "plot": str(plot_path), "daily_equity": eq_rows}


def main() -> None:
    OUT_DIR.mkdir(parents=True, exist_ok=True)

    items = [(_label(od, btf), od, btf, {**BASE_PARAMS, "or_duration_minutes": od, "breakout_timeframe": btf})
              for od in OR_DURATIONS for btf in BREAKOUT_TFS]

    print(f"=== ORB breakout-candle-SL variant grid: {SYMBOL} {DATE_FROM} -> {DATE_TO} ===", flush=True)
    print(f"Base params: {BASE_PARAMS}", flush=True)
    print(f"Grid: {len(items)} combos across {N_WORKERS} workers\n", flush=True)

    results = []
    with ProcessPoolExecutor(max_workers=N_WORKERS) as ex:
        futures = {ex.submit(_run_one, label, od, btf, params): label for label, od, btf, params in items}
        for f in as_completed(futures):
            results.append(f.result())

    results.sort(key=lambda r: (r["or_duration"], BREAKOUT_TFS.index(r["breakout_timeframe"])))
    daily_equity: dict[str, pd.Series] = {
        r["label"]: pd.Series([row["eq"] for row in r["daily_equity"]],
                               index=pd.to_datetime([row["t"] for row in r["daily_equity"]]))
        for r in results
    }

    # -- combined comparison outputs --
    summary_path = OUT_DIR / "grid_summary.json"
    summary_path.write_text(json.dumps({
        "symbol": SYMBOL, "date_from": DATE_FROM, "date_to": DATE_TO,
        "starting_balance": STARTING_BALANCE, "base_params": BASE_PARAMS,
        "results": [{k: v for k, v in r.items() if k != "daily_equity"} for r in results],
    }, indent=2, default=str), encoding="utf-8")
    print(f"Grid summary written to {summary_path}")

    print("\n=== Comparison table ===")
    header = f"{'label':<14}{'trades':>8}{'win%':>8}{'PF':>8}{'netP':>14}{'maxDD%':>10}{'sharpe':>9}{'CAGR%':>9}"
    print(header)
    for r in results:
        s = r["stats"]
        print(f"{r['label']:<14}{s['total_trades']:>8}{s['win_rate']:>8.1f}{s['profit_factor']:>8.2f}"
              f"{s['net_profit']:>14,.0f}{s['max_drawdown_pct']:>10.1f}{s['sharpe']:>9.2f}{s['cagr']:>9.1f}")

    # -- overlay chart: all 6 equity curves, indexed to 100 at start --
    fig, ax = plt.subplots(figsize=(12, 6))
    for r in results:
        eq = daily_equity[r["label"]]
        if eq.empty:
            continue
        indexed = eq / eq.iloc[0] * 100.0
        ax.plot(indexed.index, indexed.values, label=r["label"], linewidth=1.2)
    ax.set_title(f"ORB breakout-candle SL variant -- equity comparison, indexed to 100 ({SYMBOL} {DATE_FROM}->{DATE_TO})")
    ax.set_ylabel("Equity (indexed to 100)")
    ax.legend(loc="upper left", fontsize=8)
    ax.grid(alpha=0.3)
    fig.tight_layout()
    overlay_path = OUT_DIR / "grid_overlay_equity.png"
    fig.savefig(overlay_path, dpi=140)
    plt.close(fig)
    print(f"\nOverlay comparison chart written to {overlay_path}")


if __name__ == "__main__":
    main()
