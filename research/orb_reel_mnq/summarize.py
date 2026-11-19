"""ORB summary (SPEC.md). Usage: python3 summarize.py OUTDIR"""
import sys, numpy as np, pandas as pd
out = sys.argv[1]; PT, TICK, COMM = 2.0, 0.25, 2.0
rows = []; yrs = {}
for v in ('tv', 'mag'):
    x = pd.read_csv(f'{out}/trades_{v}.csv.gz', parse_dates=['day', 'open', 'close'])
    pts = (x.exit - x.entry) * x.dir
    nslip = 1 + x.why.isin(['sl', 'flat']).astype(int)                  # market entry + stop/flat exit
    for cost in (False, True):
        usd = pts * PT - ((COMM + nslip * TICK * PT) if cost else 0)
        for per, msk in (('2019-05..2026-11', x.day >= '2019'), ('2019-05..2022-12', x.day < '2023'),
                         ('2023-01..2026-11', x.day >= '2023'), ('2026', x.day >= '2026')):
            u = usd[msk]; w, l = u[u > 0].sum(), -u[u <= 0].sum(); eq = u.cumsum(); dd = (eq.cummax() - eq).max()
            rows.append(dict(path=v, costed=cost, period=per, n=len(u), win=round((u > 0).mean() * 100, 1),
                             PF=round(w / l, 2) if l else np.inf, net=round(u.sum()), maxDD=round(dd),
                             avg_win=round(u[u > 0].mean(), 1), avg_loss=round(u[u <= 0].mean(), 1)))
        if cost: yrs[v] = usd.groupby(x.day.dt.year).sum().round()
    print(v, 'exits:', x.why.value_counts().to_dict(), 'long/short:', x.dir.value_counts().to_dict(),
          'median R pts', x.R_plan.median(), 'median range', x.range.median())
T = pd.DataFrame(rows); pd.set_option('display.width', 200); print(T.to_string(index=False)); T.to_csv(f'{out}/summary.csv', index=False)
Y = pd.DataFrame(yrs); print('\ncosted USD by year:\n', Y.to_string()); Y.to_csv(f'{out}/by_year_costed.csv')
c = T[T.costed]
ok = all(((c.period == '2019-05..2026-11') & (c.PF >= 1.10)).groupby(c.path).any()) and \
     all(c[c.period.isin(['2019-05..2022-12', '2023-01..2026-11'])].net > 0)
print('\nPASS' if ok else '\nFAIL')
