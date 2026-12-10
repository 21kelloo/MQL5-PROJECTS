"""M15 design: IS 2024-06-11 -> 2025-12-31, OOS 2026 (Vantage ticks), fixed $100, spread floor 0 (real) / 8 / 15 / 20 / 30 / 40 / 50 points."""
import json, numpy as np, pandas as pd
from multiprocessing import Pool
import lh_tick as L
OUT = 'results_v6'
FROZEN = dict(tf=15, look=50, maxpos=2, expiry_h=None, squeeze=200, fixed_usd=100.0, src='vantage')
W = {'IS': ('2024-06-11', '2026-01-01'), 'OOS': ('2026-01-01', '2026-12-09')}
SPR = [0, 8, 15, 20, 30, 40, 50]


def job(a):
    name, (s, e), kw = a; r = L.run(s, e, vt_shift_ms=L.ny7_shift, **kw); tr = r['trades']; tr.to_pickle(f'{OUT}/trades/{name}.pkl')
    R = tr.R.values; n = len(R); c = np.r_[0, np.cumsum(R)]
    out = dict(name=name, start=s, end=e, spread=kw.get('min_spread', 0), trades=n, netR=round(R.sum(), 2), net_usd=round(tr.pnl.sum(), 0),
               PF=round(R[R > 0].sum() / -R[R < 0].sum(), 3) if (R < 0).any() else None, win=round(100 * (R > 0).mean(), 1) if n else None,
               edge_pts=round(R.sum() / n * 400, 1) if n else None, maxDD_usd=round(100 * (np.maximum.accumulate(c) - c).max(), 0),
               slip_mean=r['fill_slip_mean'], exits=tr.why.value_counts().to_dict() if n else {})
    print(json.dumps(out), flush=True); return out


if __name__ == '__main__':
    import os; os.makedirs(f'{OUT}/trades', exist_ok=True)
    jobs = [(f'{p}_spr{x}', w, dict(FROZEN, min_spread=x)) for x in SPR for p, w in W.items()]
    with Pool(2) as pool: res = pool.map(job, jobs, chunksize=1)
    json.dump(res, open(f'{OUT}/results.json', 'w'), indent=1); print('DONE')
