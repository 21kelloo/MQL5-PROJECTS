"""All SPEC runs (M1 edition) in parallel -> results/."""
import os, sys, json, time, numpy as np, pandas as pd
from multiprocessing import Pool
H = os.path.dirname(os.path.abspath(__file__)); sys.path[:0] = [H, f'{H}/../_common']
OUT = f'{H}/results'; os.makedirs(OUT, exist_ok=True)
RUNS = {'main 2020-now': dict(), 'main 2026-now (fresh $10k)': dict(start='2026-01-01'),
        'path flipped (intrabar order unknown)': dict(flip=True), 'Dukascopy real ask (stress)': dict(duka_ask=True),
        'commission $0': dict(comm=0.0), 'slippage 0-5 pts entries+exits': dict(slip=(5, 5)), 'slippage 0-20 pts entries+exits': dict(slip=(20, 20)),
        'risk 1%': dict(risk=0.01), 'risk 2%': dict(risk=0.02),
        **{f'spread seed {s}': dict(seed=s) for s in range(2, 11)},
        'lookback 40': dict(look=40), 'lookback 60': dict(look=60), 'SL 300': dict(sl=300), 'SL 500': dict(sl=500),
        'trail start 40': dict(tstart=40), 'trail start 60': dict(tstart=60), 'trail dist 15': dict(tdist=15), 'trail dist 25': dict(tdist=25),
        'entry offset +10 (EA default)': dict(offset=10)}


def one(item):
    name, kw = item; import lh_sim as L; t = time.time(); r = L.run(**kw); tr = r['trades']
    win = tr[tr.pnl > 0]; los = tr[tr.pnl <= 0]
    s = dict(trades=len(tr), final_usd=round(r['final']), ret_pct=round(100 * (r['final'] / 10_000 - 1), 1), maxDD_eq_pct=r['maxDD_eq_pct'],
             win=round(100 * (tr.pnl > 0).mean(), 1), avgR=round(tr.R.mean(), 3), sumR=round(tr.R.sum(), 1),
             PF=round(win.pnl.sum() / -los.pnl.sum(), 2) if len(los) and los.pnl.sum() < 0 else None,
             avg_win_pts=round(((win.close - win.open).abs() / 0.01).mean(), 1), avg_loss_pts=round(((los.close - los.open).abs() / 0.01).mean(), 1),
             exits=tr.why.value_counts().to_dict(), secs=round(time.time() - t))
    if name in ('main 2020-now', 'main 2026-now (fresh $10k)', 'path flipped (intrabar order unknown)', 'Dukascopy real ask (stress)', 'slippage 0-20 pts entries+exits', 'slippage 0-5 pts entries+exits', 'risk 1%'):
        tr.to_csv(f'{OUT}/trades_{name.split(" (")[0].replace(" ", "_").replace("%", "pct")}.csv', index=False)
        r['equity'].to_csv(f'{OUT}/equity_{name.split(" (")[0].replace(" ", "_").replace("%", "pct")}.csv')
    return name, s


if __name__ == '__main__':
    T0 = time.time()
    with Pool(3) as p: res = dict(p.map(one, RUNS.items(), chunksize=1))
    res['_timing_seconds'] = round(time.time() - T0, 1)
    json.dump(res, open(f'{OUT}/runs.json', 'w'), indent=1, default=str)
    for k, v in res.items(): print(k, v if k.startswith('_') else {x: v[x] for x in ('trades', 'ret_pct', 'maxDD_eq_pct', 'win', 'avgR', 'PF', 'avg_win_pts', 'avg_loss_pts', 'secs')})
