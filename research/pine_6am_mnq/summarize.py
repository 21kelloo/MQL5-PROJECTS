"""Summary per timeframe, raw and costed (SPEC.md). Usage: python3 summarize.py OUTDIR"""
import sys, glob, numpy as np, pandas as pd
out = sys.argv[1]; PT, TICK, COMM = 2.0, 0.25, 2.0
info = pd.read_csv(f'{out}/run_info.csv')
rows = []; yrs = {}
for _, r in info.iterrows():
    v = 'mag' if r.magnify else 'tv'
    x = pd.read_csv(f'{out}/trades_tf{r.tf}_{v}.csv.gz', parse_dates=['open', 'close'])
    pts = (x.exit - x.entry) * x.dir
    nstop = 1 + x.why.isin(['sl', 'reverse']).astype(int)        # stop fills: entry always; exit if SL or reversal
    for cost in (False, True):
        usd = pts * PT - (COMM + nstop * TICK * PT if cost else 0)
        w, l = usd[usd > 0].sum(), -usd[usd <= 0].sum()
        a = usd[x.close < '2023-01-01'].sum(); b = usd[x.close >= '2023-01-01'].sum()
        wa = usd[(x.close < '2023-01-01') & (usd > 0)].sum(); la = -usd[(x.close < '2023-01-01') & (usd <= 0)].sum()
        wb = usd[(x.close >= '2023-01-01') & (usd > 0)].sum(); lb = -usd[(x.close >= '2023-01-01') & (usd <= 0)].sum()
        eq = usd.cumsum(); dd = (eq.cummax() - eq).max()
        pf = lambda w, l: round(w / l, 2) if l > 0 else np.inf
        rows.append(dict(tf=r.tf, path=v, costed=cost, n=len(x), win=round((usd > 0).mean() * 100, 1), PF=pf(w, l),
                         net=round(usd.sum()), PF_19_22=pf(wa, la), net_19_22=round(a), PF_23_26=pf(wb, lb), net_23_26=round(b),
                         maxDD=round(dd), avg_range_pts=round(((x.exit - x.entry).abs()).median(), 2)))
        if cost: yrs[(r.tf, v)] = usd.groupby(x.close.dt.year).sum().round()
T = pd.DataFrame(rows)
T['PASS'] = False
for tf in T.tf.unique():
    c = T[(T.tf == tf) & T.costed]
    ok = all((c.PF >= 1.10) & (c.net_19_22 > 0) & (c.net_23_26 > 0))   # SPEC: PF over all >= 1.10, net > 0 in each half
    T.loc[(T.tf == tf) & T.costed, 'PASS'] = ok
pd.set_option('display.width', 250)
print(T.to_string(index=False)); T.to_csv(f'{out}/summary.csv', index=False)
Y = pd.DataFrame(yrs).fillna(0).astype(int); Y.columns = [f'{a}m_{b}' for a, b in Y.columns]
print('\ncosted USD by year:\n', Y.to_string()); Y.to_csv(f'{out}/by_year_costed.csv')
print('\n', info.to_string(index=False))
