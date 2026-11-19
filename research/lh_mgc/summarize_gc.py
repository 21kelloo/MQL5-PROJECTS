"""[GC 2013-19 copy] LH: apply commission with real (unadjusted) prices and test the pass rule (SPEC.md).
Usage: python3 summarize_mgc.py RESULTS_DIR DATA_DIR"""
import sys, numpy as np, pandas as pd
res, D = sys.argv[1], sys.argv[2]
x = pd.read_csv(f'{res}/trades_MINE+CAP.csv.gz', parse_dates=['open', 'close'])
x = x[(x.close >= '2013-07-01') & (x.close < '2020-01-01')].reset_index(drop=True)   # SPEC: stats 2013-07 .. 2019-12
P = pd.read_csv(f'{res}/presets_used.csv', index_col=0)
fac = pd.read_pickle(f'{D}/GC_fac.pkl')
# fac is per UTC bar; trades are in server time (NY + 7 h) -> convert fac's index the same way
sys.path.insert(0, '/home/claude/mql5-projects/research/sapsan_bidask/code'); import gold4 as g
fac.index = g.utc_to_server(fac.index); fac = fac[~fac.index.duplicated()].sort_index()
x['fac'] = fac.reindex(x.open, method='ffill').values
x['R1'] = P.loc[x.strat, 'SL'].values / 100 * x.ref
rows = []
for usd, comm in ((1, 0.10), (2, 0.20), (3, 0.30)):
    r = x.R - comm * x.fac / x.R1; p = r * x.risk          # portfolio units (pct), as in all LH runs
    w, l = p[p > 0].sum(), -p[p <= 0].sum()
    a = p[x.close < '2017-01-01'].sum(); b = p[x.close >= '2017-01-01'].sum()
    eq = p.cumsum(); dd = (eq.cummax() - eq).max()
    rows.append(dict(cost_usd_rt=usd, n=len(p), win=round((p > 0).mean() * 100, 1), PF=round(w / l, 2), netR=round(p.sum(), 1),
                     R_2013_16=round(a, 1), R_2017_19=round(b, 1), maxDD=round(dd, 1),
                     PASS=bool(w / l >= 1.10 and p.sum() > 0)))
    if usd == 2: x['pct_net'] = p
T = pd.DataFrame(rows); print(T.to_string(index=False)); T.to_csv(f'{res}/summary.csv', index=False)
print('\nengine R before commission: PF', round((x.R * x.risk)[x.R > 0].sum() / -(x.R * x.risk)[x.R <= 0].sum(), 2),
      'net', round((x.R * x.risk).sum(), 1))
print('\nby year at USD 2 (R):\n', x.groupby(x.close.dt.year).pct_net.sum().round(1).to_string())
print('\nby preset at USD 2 (R):\n', x.groupby('strat').pct_net.agg(['count', 'sum']).round(1).to_string())
