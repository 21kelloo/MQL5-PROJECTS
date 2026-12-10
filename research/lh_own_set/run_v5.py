"""SPEC_v5_frozen_2020.md runner. python run_v5.py vantage|duka"""
import sys, json, numpy as np, pandas as pd
from multiprocessing import Pool
import lh_tick as L
OUT = 'results_v5'
FROZEN = dict(tf=15, look=50, maxpos=2, expiry_h=None, squeeze=200, fixed_usd=100.0)
REF = dict(fixed_usd=100.0)            # old M1 set, fixed $100


def job(a):
    name, (s, e), kw = a; r = L.run(s, e, vt_shift_ms=L.ny7_shift, **kw); tr = r['trades']
    tr.to_pickle(f'{OUT}/trades/{name}.pkl'); R = tr.R.values; n = len(R)
    out = dict(name=name, start=s, end=e, trades=n, netR=round(R.sum(), 2), net_usd=round(tr.pnl.sum(), 0),
               PF=round(R[R > 0].sum() / -R[R < 0].sum(), 3) if (R < 0).any() else None, edge_pts=round(R.sum() / n * 400, 1) if n else None,
               slip_mean=r['fill_slip_mean'], placed=r['placed'])
    print(json.dumps(out), flush=True); return out


if __name__ == '__main__':
    src = sys.argv[1]
    if src == 'vantage':
        W = {'V_fresh_2024-06_2025': ('2024-06-11', '2026-01-01'), 'V_OOS_2024-06_2026': ('2024-06-11', '2026-12-09')}
    else:
        W = {'D_IS_2020_2023': ('2020-01-01', '2024-01-01'), 'D_OOS_2024_2026': ('2024-01-01', '2026-12-09')}
    jobs = []
    for w, rng_ in W.items():
        jobs.append((f'{w}_design', rng_, dict(FROZEN, src=src, duka_ask=True)))
        jobs.append((f'{w}_oldset', rng_, dict(REF, src=src, duka_ask=True)))
    with Pool(2) as p: res = p.map(job, jobs, chunksize=1)
    json.dump(res, open(f'{OUT}/{src}.json', 'w'), indent=1); print('DONE', src)
