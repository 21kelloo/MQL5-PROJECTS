"""SPEC_v3_volfilter.md runner. stage 'ticks': thresholds + 32 Vantage runs; stage 'confirm': duka ticks + candles for the selected filter."""
import os, sys, json, time, numpy as np, pandas as pd
from multiprocessing import Pool
import lh_tick as L
OUT = 'results_vol'; TRAIN = ('2026-01-01', '2026-07-01'); TEST = ('2026-07-01', '2026-12-09'); FULL = ('2026-01-01', '2026-12-09')
TOOLS = ['ADR5', 'ADR14', 'HR24']; PCT = [20, 35, 50, 65, 80]


def stats(name, s, e, r, tr):
    R = tr.R.values; gp, gl = R[R > 0].sum(), -R[R < 0].sum(); n = len(R)
    return dict(name=name, start=s, end=e, trades=n, ret_pct=round(100 * (r['final'] / 1e4 - 1), 1), maxDD_eq_pct=r['maxDD_eq_pct'],
                netR=round(R.sum(), 2), PF=round(gp / gl, 3) if gl else None, win=round(100 * (R > 0).mean(), 1) if n else None,
                edge_pts=round(R.sum() / n * 400, 1) if n else None, netR_cost10=round(R.sum() - 0.025 * n, 1), netR_cost20=round(R.sum() - 0.05 * n, 1),
                days_traded=int(pd.to_datetime(tr.date).nunique()) if n else 0)


def tjob(a):
    name, (s, e), kw = a; r = L.run(s, e, vt_shift_ms=L.ny7_shift, **dict(dict(src='vantage'), **kw)); tr = r['trades']
    tr.to_pickle(f'{OUT}/trades/{name}.pkl'); r['equity'].to_pickle(f'{OUT}/trades/{name}_eq.pkl')
    out = dict(stats(name, s, e, r, tr), **kw); print(json.dumps(out), flush=True); return out


def cjob(a):
    import lh_sim as C
    name, (s, e), kw = a; r = C.run(s, e, **kw); tr = r['trades']; tr.to_pickle(f'{OUT}/trades/{name}.pkl'); r['equity'].to_pickle(f'{OUT}/trades/{name}_eq.pkl')
    out = dict(stats(name, s, e, r, tr), **kw)
    y = tr.groupby(tr.date.dt.year).R; out['yearly'] = {int(k): dict(trades=len(g), netR=round(g.sum(), 1), PF=round(g[g > 0].sum() / -g[g < 0].sum(), 3)) for k, g in y}
    print(json.dumps(out), flush=True); return out


if __name__ == '__main__':
    stage = sys.argv[1]
    if stage == 'ticks':
        v = L.vol_cache('vantage'); srv = __import__('vol').srv_time(v.index.values); sm = srv.hour * 60 + srv.minute
        msk = (v.index.values >= pd.Timestamp(TRAIN[0]).value // 60_000_000_000) & (v.index.values < pd.Timestamp(TRAIN[1]).value // 60_000_000_000) & (sm >= 180) & (sm <= 1260)
        TH = {t: {p: round(float(np.nanpercentile(v[t].values[msk], p)), 4) for p in PCT} for t in TOOLS}
        json.dump(TH, open(f'{OUT}/thresholds.json', 'w'), indent=1); print('THRESHOLDS', TH, flush=True)
        jobs = []
        for per, w in (('TRAIN', TRAIN), ('TEST', TEST)):
            jobs.append((f'{per}_base', w, {}))
            for t in TOOLS:
                for p in PCT: jobs.append((f'{per}_{t}_p{p}', w, dict(vol=t, vol_thr=TH[t][p])))
        with Pool(2) as pool: res = pool.map(tjob, jobs, chunksize=1)
        json.dump(res, open(f'{OUT}/ticks.json', 'w'), indent=1)
        tr_ = {r['name']: r for r in res if r['name'].startswith('TRAIN')}
        ok = [r for r in tr_.values() if (r['PF'] or 0) > 1.1 and r['trades'] >= 150]; best = max(ok, key=lambda r: r['ret_pct'])
        json.dump(dict(selected=best['name'], vol=best.get('vol'), vol_thr=best.get('vol_thr')), open(f'{OUT}/selected.json', 'w'), indent=1); print('SELECTED', best['name'])
    elif stage == 'confirm':
        S = json.load(open(f'{OUT}/selected.json')); kw = dict(vol=S['vol'], vol_thr=S['vol_thr']) if S['vol'] else {}
        tj = [('DUKA_FULL_base', FULL, dict(src='duka', duka_ask=True)), ('DUKA_FULL_sel', FULL, dict(src='duka', duka_ask=True, **kw))]
        with Pool(2) as pool: res = pool.map(tjob, tj, chunksize=1)
        with Pool(2) as pool: res += pool.map(cjob, [('CANDLE_2020_25_base', ('2020-01-01', '2026-01-01'), {}), ('CANDLE_2020_25_sel', ('2020-01-01', '2026-01-01'), kw)], chunksize=1)
        json.dump(res, open(f'{OUT}/confirm.json', 'w'), indent=1); print('CONFIRM_DONE')
