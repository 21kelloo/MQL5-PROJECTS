"""SPEC_v2_ticks.md program on Vantage raw XAUUSD+ ticks (main) - grid 42 x IS/OOS, baseline, selection, latency stress."""
import os, sys, json, time, itertools, numpy as np, pandas as pd
from multiprocessing import Pool
import lh_tick as L
OUT = 'results_tick'; IS = ('2026-01-01', '2026-04-01'); OOS = ('2026-04-01', '2026-12-09'); FULL = ('2026-01-01', '2026-12-09')
OFFS = [0, 0.005, 0.01, 0.02, 0.05, 0.10, 0.14]; SQS = [400, 200, 150, 100, 60, 40]


def job(a):
    name, (s, e), kw = a; t0 = time.time()
    r = L.run(s, e, vt_shift_ms=L.ny7_shift, **dict(dict(src='vantage'), **kw)); tr = r['trades']  # kw may override src
    tr.to_pickle(f'{OUT}/trades/{name}.pkl'); r['equity'].to_pickle(f'{OUT}/trades/{name}_eq.pkl')
    R = tr.R.values; gp, gl = R[R > 0].sum(), -R[R < 0].sum()
    out = dict(name=name, start=s, end=e, **{k: v for k, v in kw.items()}, trades=len(tr), final=round(r['final'], 2),
               ret_pct=round(100 * (r['final'] / 1e4 - 1), 1), maxDD_eq_pct=r['maxDD_eq_pct'], netR=round(R.sum(), 2),
               PF=round(gp / gl, 3) if gl else None, win=round(100 * (R > 0).mean(), 1) if len(R) else None,
               placed=r['placed'], rejected=r['rejected'], slip_mean=r['fill_slip_mean'], slip_p95=r['fill_slip_p95'],
               exits=tr.why.value_counts().to_dict() if len(tr) else {}, secs=round(time.time() - t0))
    print(json.dumps(out), flush=True); return out


if __name__ == '__main__':
    stage = sys.argv[1]
    if stage == 'grid':
        jobs = [('base_FULL', FULL, {})]
        for per, rng_ in (('IS', IS), ('OOS', OOS)):
            for o, q in itertools.product(OFFS, SQS): jobs.append((f'{per}_off{o}_sq{q}', rng_, dict(off=o, squeeze=q)))
    elif stage == 'posthoc':   # python run_tick.py posthoc <duka_end>  (labelled POST-HOC in the report)
        jobs = [('post_FULL_gmt', FULL, dict(sess_gmt=True)), ('post_IS_duka', ('2026-01-01', sys.argv[2]), dict(src='duka', duka_ask=True)),
                ('post_IS_vt_sameperiod', ('2026-01-01', sys.argv[2]), {})]
    elif stage == 'duka':   # POST-HOC cross-check on Dukascopy ticks (real ask), full year
        jobs = [('post_OOS_duka', OOS, dict(src='duka', duka_ask=True)), ('post_FULL_duka', FULL, dict(src='duka', duka_ask=True))]
    else:   # stress: python run_tick.py stress <off> <sq>
        o, q = float(sys.argv[2]), int(sys.argv[3]); jobs = []
        for per, rng_ in (('IS', IS), ('OOS', OOS)):
            for lat in (500, 2000): jobs.append((f'{per}_off{o}_sq{q}_lat{lat}', rng_, dict(off=o, squeeze=q, lat_ms=lat)))
        jobs.append((f'FULL_off{o}_sq{q}', FULL, dict(off=o, squeeze=q)))
    with Pool(2) as p: res = p.map(job, jobs, chunksize=1)
    json.dump(res, open(f'{OUT}/{stage}.json', 'w'), indent=1); print('STAGE_DONE', stage)
