"""SPEC_v7_htf_2024.md: select on 2024-06-11..2025-12-31 (Vantage), OOS 2026, fixed $100."""
import os, sys, json, itertools, numpy as np, pandas as pd
from multiprocessing import Pool
import lh_tick as L
OUT = 'results_v7'; IS = ('2024-06-11', '2026-01-01'); OOS = ('2026-01-01', '2026-12-09')
TFS = [15, 30, 60]; LOOKS = [25, 50, 75]; MAXP = [2, 4]; RVS = [None, 0.9, 1.0, 1.1, 1.25]; SQ = [200, 150, 100, 60, 40]; SPR = [8, 15, 20, 30, 40, 50]


def kw_of(tf, lk, mp, rv, sq=400, **x):
    k = dict(src='vantage', tf=tf, look=lk, maxpos=mp, expiry_h=None, squeeze=sq, fixed_usd=100.0, **x)
    if rv: k.update(vol='RV', vol_thr=rv)
    return k


def job(a):
    name, (s, e), kw = a; r = L.run(s, e, vt_shift_ms=L.ny7_shift, **kw); tr = r['trades']; tr.to_pickle(f'{OUT}/trades/{name}.pkl')
    R = tr.R.values; n = len(R); c = np.r_[0, np.cumsum(R)]
    out = dict(name=name, trades=n, net_usd=round(tr.pnl.sum(), 0) if n else 0.0, netR=round(R.sum(), 2),
               PF=round(R[R > 0].sum() / -R[R < 0].sum(), 3) if (R < 0).any() else (99.0 if n else None), win=round(100 * (R > 0).mean(), 1) if n else None,
               edge_pts=round(R.sum() / n * 400, 1) if n else None, net_cost20_usd=round(100 * (R.sum() - 0.05 * n), 0), maxDD_usd=round(100 * (np.maximum.accumulate(c) - c).max(), 0),
               slip_mean=r['fill_slip_mean'], **{k: v for k, v in kw.items() if k in ('tf', 'look', 'maxpos', 'vol_thr', 'squeeze', 'min_spread')})
    print(json.dumps(out, default=str), flush=True); return out


def pick(res, prefix):
    c = [r for r in res if r['name'].startswith(prefix) and (r['PF'] or 0) > 1.1 and r['trades'] >= 50]
    return max(c, key=lambda r: r['net_usd']) if c else None


if __name__ == '__main__':
    os.makedirs(f'{OUT}/trades', exist_ok=True); W = 2
    combos = list(itertools.product(TFS, LOOKS, MAXP, RVS))
    jobs = [(f'{per}_A_M{tf}_L{lk}_max{mp}_rv{rv}', w, kw_of(tf, lk, mp, rv)) for per, w in (('IS', IS), ('OOS', OOS)) for tf, lk, mp, rv in combos]
    with Pool(W) as p: A = p.map(job, jobs, chunksize=1)
    json.dump(A, open(f'{OUT}/stageA.json', 'w'), indent=1, default=str)
    wa = pick(A, 'IS_A_'); print('A_WINNER', wa and wa['name'], flush=True)
    if not wa: json.dump(dict(A=None), open(f'{OUT}/selected.json', 'w')); print('ALL_DONE'); sys.exit()
    base = dict(tf=wa['tf'], lk=wa['look'], mp=wa['maxpos'], rv=wa.get('vol_thr'))
    jobs = [(f'{per}_B_sq{q}', w, kw_of(**base, sq=q)) for per, w in (('IS', IS), ('OOS', OOS)) for q in SQ]
    with Pool(W) as p: B = p.map(job, jobs, chunksize=1)
    Bt = B + [dict(r, name=r['name'].replace('_A_', '_B_sq400_'), squeeze=400) for r in A if r['name'] in (wa['name'], wa['name'].replace('IS_', 'OOS_', 1))]
    wb = pick(Bt, 'IS_B_'); sq = wb['squeeze'] if wb else 400; print('B_WINNER squeeze', sq, flush=True)
    jobs = [(f'{per}_C_spr{x}', w, kw_of(**base, sq=sq, min_spread=x)) for per, w in (('IS', IS), ('OOS', OOS)) for x in SPR]
    with Pool(W) as p: C = p.map(job, jobs, chunksize=1)
    json.dump(dict(B=Bt, C=C), open(f'{OUT}/stageBC.json', 'w'), indent=1, default=str)
    json.dump(dict(A=wa['name'], base=base, squeeze=sq), open(f'{OUT}/selected.json', 'w'), indent=1, default=str); print('ALL_DONE', flush=True)
