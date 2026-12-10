"""POST-HOC (after results): does the LH edge depend on trend, volatility or activity? Vantage ticks, baseline continuous run."""
import numpy as np, pandas as pd, lh_tick as L
tr = pd.read_pickle('results_tick/trades/base_FULL.pkl'); tr['day'] = pd.to_datetime(tr.open_ms, unit='ms').dt.normalize()
tr['pts'] = (tr.close - tr.open) * tr.dir / 0.01
D = []
for ym in [f'2026-{m:02d}' for m in range(1, 13)]:
    t, b, a = L.vantage_ticks(ym, L.ny7_shift)
    s = pd.Series(b, index=pd.to_datetime(t, unit='ms'))
    g = s.resample('1D'); d = pd.DataFrame({'o': g.first(), 'h': g.max(), 'l': g.min(), 'c': g.last(), 'ticks': g.count()}).dropna()
    D.append(d)
d = pd.concat(D); d = d[d.ticks > 10000]
d['range_pts'] = (d.h - d.l) / 0.01; d['move_pct'] = 100 * (d.c / d.o - 1)
day = tr.groupby('day').agg(R=('R', 'sum'), n=('R', 'size'), avgwin=('pts', lambda x: x[x > 0].mean()))
j = d.join(day, how='inner')
j['volq'] = pd.qcut(j.range_pts, 4, labels=['Q1 quiet', 'Q2', 'Q3', 'Q4 wild'])
j['trend'] = pd.cut(j.move_pct, [-99, -0.5, 0.5, 99], labels=['down day (< -0.5%)', 'flat day', 'up day (> +0.5%)'])
j['actq'] = pd.qcut(j.ticks, 4, labels=['Q1 low', 'Q2', 'Q3', 'Q4 high'])
print('DAYS', len(j))
for k in ('volq', 'trend', 'actq'):
    print(j.groupby(k, observed=True).agg(days=('R', 'size'), R_per_day=('R', 'mean'), pos_days_pct=('R', lambda x: round(100 * (x > 0).mean())), avg_win_pts=('avgwin', 'mean'), range_pts=('range_pts', 'mean')).round(2), '\n')
print('corr day R vs range', round(j.R.corr(j.range_pts), 3), ' vs ticks', round(j.R.corr(j.ticks), 3), ' vs move%', round(j.R.corr(j.move_pct), 3), ' vs |move%|', round(j.R.corr(j.move_pct.abs()), 3))
m = j.groupby(j.index.to_period('M')).agg(R=('R', 'sum'), range_pts=('range_pts', 'mean'), ticks_k=('ticks', lambda x: x.mean() / 1000), avgwin=('avgwin', 'mean'))
m['gold_month_%'] = (d.c.groupby(d.index.to_period('M')).last() / d.o.groupby(d.index.to_period('M')).first() - 1).mul(100)
print(m.round(1)); print('monthly corr R vs range', round(m.R.corr(m.range_pts), 2), 'vs gold month %', round(m.R.corr(m['gold_month_%']), 2), 'vs ticks', round(m.R.corr(m.ticks_k), 2))
print('\nlong vs short by month (R):'); print(tr.assign(m=tr.day.dt.to_period('M'), side=np.where(tr.dir > 0, 'long', 'short')).pivot_table(index='m', columns='side', values='R', aggfunc='sum').round(1).T)
