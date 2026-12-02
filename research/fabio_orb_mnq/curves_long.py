"""Equity curves of Fabio ORB longs only (exploratory view, not a new test): 2020+ and 2026 YTD, 1 R = $500."""
import numpy as np, pandas as pd, matplotlib; matplotlib.use('Agg'); import matplotlib.pyplot as plt
t = pd.read_csv('results/trades_long_only.csv', parse_dates=['day', 'xtime'])
t['R'] = (t.pnl_pts * 2.0 - 2.0) / (t.risk_pts * 2.0); t['usd'] = 500 * t.R
def stats(s):
    e = s.R.cumsum(); dd = (e.cummax().clip(lower=0) - e).max(); w, l = s.R[s.R > 0].sum(), -s.R[s.R < 0].sum()
    m = s.groupby(s.day.dt.to_period('M')).R.sum()
    return dict(trades=len(s), win=round(100 * (s.R > 0).mean(), 1), pf=round(w / l, 2), netR=round(s.R.sum(), 1),
                net_usd=round(500 * s.R.sum()), maxddR=round(dd, 1), maxdd_usd=round(500 * dd), pos_months=f"{(m > 0).sum()}/{len(m)}")
fig, ax = plt.subplots(2, 1, figsize=(12, 9))
for a, (lab, s) in zip(ax, [('2020 → Nov 2026', t[t.day >= '2020-01-01']), ('2026 (Jan → 18 Nov)', t[t.day >= '2026-01-01'])]):
    s = s.sort_values('xtime'); e = s.usd.cumsum(); st = stats(s); print(lab, st)
    a.plot(s.xtime, e.values, color='#1f77b4', lw=1.6); a.fill_between(s.xtime, e.values, e.cummax().values, color='#d62728', alpha=0.25)
    a.axhline(0, color='grey', lw=0.6); a.grid(alpha=0.3)
    a.yaxis.set_major_formatter(matplotlib.ticker.FuncFormatter(lambda v, p: f'${v:,.0f}'))
    a.set_title(f"Fabio NY ORB, longs only, MNQ — {lab}: {st['trades']} trades, win {st['win']}%, PF {st['pf']}, "
                f"net {st['netR']} R (\${st['net_usd']:,}), max DD {st['maxddR']} R (\${st['maxdd_usd']:,})", fontsize=10)
    a.set_ylabel('Profit (\$, \$500 risk per trade)')
plt.tight_layout(); plt.savefig('results/fabio_longs_equity.png', dpi=130)
m = t[t.day >= '2026-01-01'].groupby(t.day.dt.to_period('M')).R.sum().round(1); print('2026 by month R:', m.to_dict())
y = t[t.day >= '2020-01-01'].groupby(t.day.dt.year).R.sum().round(1); print('by year R:', y.to_dict())
