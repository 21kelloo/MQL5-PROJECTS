"""SPEC v8: frozen v7 design on GC (bar path) + calibration of the bar-path method on Vantage bars."""
import os, sys, json, numpy as np
from multiprocessing import Pool
sys.path.insert(0, os.path.abspath('../lh_own_set')); os.chdir(os.path.abspath('../lh_own_set')); import lh_tick as L
OUT = 'D:/MQL5-PROJECTS/research/lh_gc_v8/results'
D = dict(tf=30, look=25, maxpos=2, expiry_h=None, squeeze=400, fixed_usd=100.0, vol='RV', vol_thr=0.9)
JOBS = [('CAL_IS_vbars', ('2024-06-11', '2026-01-01'), dict(src='vbars')), ('CAL_OOS_vbars', ('2026-01-01', '2026-12-09'), dict(src='vbars')),
        ('GC_IS', ('2020-01-01', '2024-01-01'), dict(src='gc', comm=5.0)), ('GC_OOS', ('2024-01-01', '2026-12-09'), dict(src='gc', comm=5.0)),
        ('GC_IS_x20', ('2020-01-01', '2024-01-01'), dict(src='gc', comm=5.0, extra_spr=20)),
        ('GC_OOS_x10', ('2024-01-01', '2026-12-09'), dict(src='gc', comm=5.0, extra_spr=10)), ('GC_OOS_x20', ('2024-01-01', '2026-12-09'), dict(src='gc', comm=5.0, extra_spr=20))]
def job(a):
    name, (s, e), kw = a; r = L.run(s, e, **dict(D, **kw)); tr = r['trades']; tr.to_pickle(f'{OUT}/trades/{name}.pkl')
    R = tr.R.values; n = len(R); c = np.r_[0, np.cumsum(R)]
    out = dict(name=name, trades=n, net_usd=round(tr.pnl.sum(), 0) if n else 0.0, PF=round(R[R > 0].sum() / -R[R < 0].sum(), 3) if (R < 0).any() else None,
               win=round(100 * (R > 0).mean(), 1) if n else None, edge_pts=round(R.sum() / n * 400, 1) if n else None,
               net_cost20_usd=round(100 * (R.sum() - 0.05 * n), 0), maxDD_usd=round(100 * (np.maximum.accumulate(c) - c).max(), 0),
               yearly={str(k): round(v, 0) for k, v in tr.groupby(tr.date.dt.year).pnl.sum().items()}, why=tr.why.value_counts().to_dict())
    print(json.dumps(out), flush=True); return out
if __name__ == '__main__':
    with Pool(2) as p: res = p.map(job, JOBS, chunksize=1)
    json.dump(res, open(f'{OUT}/summary.json', 'w'), indent=1); print('ALL_DONE', flush=True)
