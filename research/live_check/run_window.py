"""Run every SAPSAN strategy (same jobs as run_sapsan_ba.py m1) on the rebuilt M1W window (2025-03 .. 2026-11-13).
Usage: python3 run_window.py REPO_ROOT OUTDIR"""
import os, sys, pandas as pd
root, out = sys.argv[1], sys.argv[2]
sys.path.insert(0, f'{root}/research/sapsan_bidask/code')
import run_sapsan_ba as RS, ba_sims as B
for sym, jobs in RS.M1_JOBS.items():
    path = B.load(sym, 'M1W'); print(sym, len(path), path.index[0], path.index[-1], flush=True)
    res = pd.concat([RS.one(sym, tag, kind, kw, path) for tag, kind, kw in jobs])
    res.to_csv(f'{out}/trades_m1w_{sym}.csv', index=False)
