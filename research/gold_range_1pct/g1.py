"""Gold range breakout, 1 % stop - exactly SPEC.md. Reuses the fx_range_breakout engine (fxrb.py)."""
import os, sys, numpy as np, pandas as pd
H = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, f'{H}/../fx_range_breakout')
import fxrb
OUT = f'{H}/results'; os.makedirs(OUT, exist_ok=True)
IS, OOS = ('2008-01-01', '2019-12-31'), ('2020-01-01', '2026-10-30')
comm = lambda e: 0.07
d = fxrb.load('XAUUSD'); print('XAUUSD', len(d), d.index[0], d.index[-1], flush=True)
rows, chosen, years = [], [], []
for rn, (rs, re) in fxrb.RANGES.items():
    ents = fxrb.entries(d, rs, re); tab = []
    for slm, tps in (('pct1', fxrb.TPS), ('opp', [None])):
        for tp in tps:
            t = fxrb.simulate(d, ents, slm, tp, comm)
            t.to_csv(f'{OUT}/trades_{rn}_{slm}_{tp}.csv', index=False)
            i = t[(t.day >= IS[0]) & (t.day <= IS[1])].R; o = t[(t.day >= OOS[0]) & (t.day <= OOS[1])].R
            r = dict(range=rn, sl=slm, tp='none' if tp is None else tp, ref=slm == 'opp')
            r.update({f'IS_{k}': v for k, v in fxrb.st(i).items()}); r.update({f'OOS_{k}': v for k, v in fxrb.st(o).items()})
            r['_t'] = t; tab.append(r)
    T = pd.DataFrame(tab); m = ~T.ref; ix = T.index[m].tolist(); T['plateau'] = np.nan
    for n, k in enumerate(ix): T.loc[k, 'plateau'] = T.loc[ix[max(0, n - 1): n + 2], 'IS_pf'].mean()
    T['eligible'] = m & (T.IS_pf >= 1.10) & (T.IS_net_R > 0); T['chosen'] = False
    el = T[T.eligible]
    if len(el):
        k = el.plateau.idxmax(); T.loc[k, 'chosen'] = True; c = T.loc[k]
        res = 'PASS' if (c.OOS_pf >= 1.10 and c.OOS_net_R > 0) else 'FAIL'
        tt = c['_t']; y = tt.groupby(tt.day.dt.year).R.agg(['size', 'sum']).round(1); y['range'] = rn; years.append(y)
    else: res = 'FAIL (nothing eligible in-sample)'
    chosen.append(dict(range=rn, result=res, **(T.loc[k].drop('_t').to_dict() if len(el) else {})))
    rows.append(T.drop(columns='_t')); print(T.drop(columns='_t').to_string(index=False), flush=True)
pd.concat(rows).to_csv(f'{OUT}/all_variants.csv', index=False)
C = pd.DataFrame(chosen); C.to_csv(f'{OUT}/chosen.csv', index=False); print(C[['range', 'result']].to_string(index=False))
if years: Y = pd.concat(years); Y.to_csv(f'{OUT}/by_year_chosen.csv'); print(Y.to_string())
