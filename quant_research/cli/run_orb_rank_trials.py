"""CLI: rank a run_orb_is_oos.py Optuna study's COMPLETED in-sample
trials by four individual metrics separately (lowest max drawdown,
highest net profit/return, highest recovery factor, highest win rate)
instead of the single weighted objective score -- so a human can see
the tradeoffs across metrics and pick a final shortlist themselves,
rather than trusting one automatically-blended number.

Pure read-only aggregation over each trial's already-stored
`user_attrs["stats"]"/"params"` (set during the IS search in
run_orb_is_oos.py) -- no backtest is re-run here. Safe to point at a
study that is STILL RUNNING (reads whatever has completed so far).

Usage:
    python -m quant_research.cli.run_orb_rank_trials \\
        --db quant_research/runs/optuna_storage/nq_is_oos_fixed_20260813_221435.db \\
        --min-trades 100 --top-k 5
"""
from __future__ import annotations

import argparse
import glob
import os

import optuna

optuna.logging.set_verbosity(optuna.logging.WARNING)


def _latest_db(pattern: str) -> str:
    files = sorted(glob.glob(pattern), key=os.path.getmtime)
    if not files:
        raise SystemExit(f"No study DB files matched {pattern!r}")
    return files[-1]


def _fmt(rank: int, t, extra: str) -> str:
    s = t.user_attrs["stats"]
    p = t.user_attrs["params"]
    return (f"  #{rank}  trial={t.number:3d}  {extra}\n"
            f"        trades={s['total_trades']:4d}  win%={s['win_rate']:5.1f}  PF={s['profit_factor']:5.2f}  "
            f"sharpe={s['sharpe']:6.2f}  maxDD%={s['max_drawdown_pct']:6.1f}  "
            f"recFactor={s['recovery_factor']:6.2f}  netP=${s['net_profit']:>10,.0f}  CAGR%={s['cagr']:6.1f}\n"
            f"        params: {p}")


def main() -> None:
    p = argparse.ArgumentParser()
    p.add_argument("--db", default=None, help="Exact .db path; if omitted, uses the newest nq_is_oos_fixed_*.db")
    p.add_argument("--pattern", default="quant_research/runs/optuna_storage/nq_is_oos_fixed_*.db")
    p.add_argument("--min-trades", type=int, default=100,
                   help="Sanity floor -- excludes low-sample-size trials from ranking (avoids a 3-trade "
                        "100%% win rate or a lucky-fluke recovery factor looking artificially best).")
    p.add_argument("--top-k", type=int, default=5)
    args = p.parse_args()

    db = args.db or _latest_db(args.pattern)
    storage_url = f"sqlite:///{os.path.abspath(db)}"
    study_name = os.path.basename(db)[:-3]
    study = optuna.load_study(study_name=study_name, storage=storage_url)

    trials = study.trials
    completed = [t for t in trials if t.state == optuna.trial.TrialState.COMPLETE]
    running = [t for t in trials if t.state == optuna.trial.TrialState.RUNNING]
    pruned = [t for t in trials if t.state == optuna.trial.TrialState.PRUNED]
    print(f"Study: {study_name}\nDB: {db}")
    print(f"Trials so far: {len(trials)} total | {len(completed)} completed | "
          f"{len(running)} running | {len(pruned)} pruned")

    eligible = [t for t in completed if t.user_attrs.get("stats", {}).get("total_trades", 0) >= args.min_trades]
    excluded = len(completed) - len(eligible)
    print(f"Eligible for ranking (>= {args.min_trades} trades): {len(eligible)} "
          f"({excluded} completed trial(s) excluded for too few trades)")

    if not eligible:
        raise SystemExit("No eligible completed trials yet -- try again once more trials finish.")

    def rank_by(key, reverse=True, label=""):
        ranked = sorted(eligible, key=key, reverse=reverse)
        # de-dupe by params (same param set could appear more than once across workers)
        seen = set()
        out = []
        for t in ranked:
            pkey = tuple(sorted(t.user_attrs["params"].items()))
            if pkey in seen:
                continue
            seen.add(pkey)
            out.append(t)
            if len(out) >= args.top_k:
                break
        print(f"\n=== Top {len(out)} by {label} ===")
        for i, t in enumerate(out, start=1):
            s = t.user_attrs["stats"]
            print(_fmt(i, t, f"{label}={key(t):.4f}" if not isinstance(key(t), int) else f"{label}={key(t)}"))
        return out

    low_dd = rank_by(lambda t: abs(t.user_attrs["stats"]["max_drawdown_pct"]), reverse=False, label="LOWEST max drawdown %")
    max_ret = rank_by(lambda t: t.user_attrs["stats"]["net_profit"], reverse=True, label="HIGHEST net profit / return")
    high_rec = rank_by(lambda t: min(t.user_attrs["stats"]["recovery_factor"], 1e6), reverse=True, label="HIGHEST recovery factor")
    high_wr = rank_by(lambda t: t.user_attrs["stats"]["win_rate"], reverse=True, label="HIGHEST win rate")

    union: dict[tuple, int] = {}
    for group in (low_dd, max_ret, high_rec, high_wr):
        for t in group:
            pkey = tuple(sorted(t.user_attrs["params"].items()))
            union.setdefault(pkey, t.number)

    print(f"\n=== Union across all 4 lists: {len(union)} distinct parameter set(s) (trial numbers) ===")
    print(sorted(union.values()))


if __name__ == "__main__":
    main()
