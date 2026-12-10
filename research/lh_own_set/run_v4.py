"""SPEC_v4_htf_rv.md: stage A (90 combos + reference, TRAIN/TEST), stage B (squeeze on the A-winner), confirmation."""
import os, sys, json, itertools, numpy as np, pandas as pd
from multiprocessing import Pool
import lh_tick as L
OUT = 'results_v4'; TRAIN = ('2026-01-01', '2026-07-01'); TEST = ('2026-07-01', '2026-12-09'); FULL = ('2026-01-01', '2026-12-09')
TFS = [15, 30, 60]; LOOKS = [25, 50, 75]; MAXP = [2, 4]; RVS = [None, 0.9, 1.0, 1.1, 1.25]; SQ = [400, 200, 150, 100, 60, 40]


def kw_of(tf, lk, mp, rv, sq=400, **x):
    k = dict(tf=tf, look=lk, maxpos=mp, expiry_h=None, squeeze=sq, **x)
    if rv: k.update(vol='RV', vol_thr=rv)
    return k


def job(a):
    name, (s, e), kw = a; r = L.run(s, e, vt_shift_ms=L.ny7_shift, **dict(dict(src='vantage'), **kw)); tr = r['trades']
    tr.to_pickle(f'{OUT}/trades/{name}.pkl'); r['equity'].to_pickle(f'{OUT}/trades/{name}_eq.pkl')
    R = tr.R.values; n = len(R); gp, gl = R[R > 0].sum(), -R[R < 0].sum()
    out = dict(name=name, start=s, end=e, trades=n, ret_pct=round(100 * (r['final'] / 1e4 - 1), 1), maxDD_eq_pct=r['maxDD_eq_pct'], netR=round(R.sum(), 2),
               PF=round(gp / gl, 3) if gl else (99.0 if gp else None), win=round(100 * (R > 0).mean(), 1) if n else None,
               edge_pts=round(R.sum() / n * 400, 1) if n else None, netR_cost10=round(R.sum() - 0.025 * n, 1), netR_cost20=round(R.sum() - 0.05 * n, 1),
               days_traded=int(pd.to_datetime(tr.date).nunique()) if n else 0, placed=r['placed'], slip_mean=r['fill_slip_mean'],
               exits=tr.why.value_counts().to_dict() if n else {}, **{k: v for k, v in kw.items() if k not in ('src',)})
    print(json.dumps(out, default=str), flush=True); return out


def pick(res, prefix):
    c = [r for r in res if r['name'].startswith(prefix) and (r['PF'] or 0) > 1.1 and r['trades'] >= 50]
    return max(c, key=lambda r: r['ret_pct']) if c else None


if __name__ == '__main__':
    W = 2
    jobs = [('TRAIN_ref', TRAIN, {}), ('TEST_ref', TEST, {})]
    combos = list(itertools.product(TFS, LOOKS, MAXP, RVS))
    for per, w in (('TRAIN', TRAIN), ('TEST', TEST)):
        for tf, lk, mp, rv in combos: jobs.append((f'{per}_A_M{tf}_L{lk}_max{mp}_rv{rv}', w, kw_of(tf, lk, mp, rv)))
    with Pool(W) as p: A = p.map(job, jobs, chunksize=1)
    json.dump(A, open(f'{OUT}/stageA.json', 'w'), indent=1, default=str)
    wa = pick(A, 'TRAIN_A_'); print('A_WINNER', wa and wa['name'], flush=True)
    if not wa: json.dump(dict(A=None), open(f'{OUT}/selected.json', 'w')); sys.exit()
    base = dict(tf=wa['tf'], lk=wa['look'], mp=wa['maxpos'], rv=wa.get('vol_thr'))
    jobs = [(f'{per}_B_sq{q}', w, kw_of(**base, sq=q)) for per, w in (('TRAIN', TRAIN), ('TEST', TEST)) for q in SQ[1:]]
    with Pool(W) as p: B = p.map(job, jobs, chunksize=1)
    Bt = B + [dict(r, name=r['name'].replace('_A_', '_B_sq400_')) for r in A if r['name'] in (wa['name'], wa['name'].replace('TRAIN', 'TEST'))]
    wb = pick(Bt, 'TRAIN_B_'); sq = wb['squeeze'] if wb else 400; print('B_WINNER squeeze', sq, flush=True)
    jobs = [('TRAIN_final_lat500', TRAIN, kw_of(**base, sq=sq, lat_ms=500)), ('TEST_final_lat500', TEST, kw_of(**base, sq=sq, lat_ms=500)),
            ('DUKA_final', FULL, kw_of(**base, sq=sq, src='duka', duka_ask=True)), ('DUKA_ref', FULL, dict(src='duka', duka_ask=True)),
            ('FULL_final', FULL, kw_of(**base, sq=sq))]
    with Pool(W) as p: C = p.map(job, jobs, chunksize=1)
    json.dump(dict(B=Bt, C=C), open(f'{OUT}/stageBC.json', 'w'), indent=1, default=str)
    json.dump(dict(A=wa['name'], base=base, squeeze=sq), open(f'{OUT}/selected.json', 'w'), indent=1, default=str); print('ALL_DONE', flush=True)
