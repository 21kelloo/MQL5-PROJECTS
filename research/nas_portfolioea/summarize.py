"""Summaries for the PortfolioEA NAS test (SPEC.md). Usage: python3 summarize.py REPO_ROOT OUTDIR"""
import sys, glob, numpy as np, pandas as pd
import matplotlib; matplotlib.use('Agg'); import matplotlib.pyplot as plt
root, out = sys.argv[1], sys.argv[2]
x = pd.read_csv(f'{out}/trades.csv.gz', parse_dates=['open', 'close'])
PER = (('2013-05..2019', '2013-05-01', '2020-01-01'), ('2020..2026-11', '2020-01-01', '2026-11-14'),
       ('2025-01..2026-08 (Python OOS window)', '2025-01-01', '2026-08-10'))


def st(g, a, b):
    r = g.R.values; e = np.cumsum(r); yrs = (pd.Timestamp(b) - max(pd.Timestamp(a), g.open.min())).days / 365.25
    y = g.groupby(g.close.dt.year).R.sum()
    return dict(trades=len(r), win=round((r > 0).mean() * 100, 1), PF=round(r[r > 0].sum() / -r[r <= 0].sum(), 2),
                netR=round(r.sum(), 1), R_yr=round(r.sum() / yrs, 1), maxDD_R=round(float((np.maximum.accumulate(np.r_[0, e])[1:] - e).max()), 1),
                yrs_pos=f'{(y > 0).sum()}/{len(y)}', trades_yr=round(len(r) / yrs))
rows = [dict(strat=s, period=p, **st(g[(g.open >= a) & (g.open < b)], a, b)) for s, g in x.groupby('strat') for p, a, b in PER]
S = pd.DataFrame(rows); S.to_csv(f'{out}/summary.csv', index=False); pd.set_option('display.width', 220); print(S.to_string(index=False))
ok = S[S.period != PER[2][0]].groupby('strat').apply(lambda g: bool(((g.PF >= 1.10) & (g.netR > 0)).all()))
print('\nPASS:', ', '.join(ok[ok].index) or 'none', '| FAIL:', ', '.join(ok[~ok].index) or 'none')
yr = x.pivot_table(index=x.close.dt.year, columns='strat', values='R', aggfunc='sum').round(1); print('\n', yr.to_string())
yr.to_csv(f'{out}/R_by_year.csv')
fig, ax = plt.subplots(figsize=(13, 6), dpi=120)
for s, g in x.sort_values('close').groupby('strat'): ax.plot(g.close, g.R.cumsum(), lw=1.3, label=s)
ax.axhline(0, c='k', lw=.6); ax.grid(alpha=.25); ax.legend(); ax.set_ylabel('cumulative R (closed trades)')
ax.set_title('PortfolioEA NAS strategies on Dukascopy US100 bid/ask, 2013-05 .. 2026-11 (R = stop distance)', fontsize=10)
plt.tight_layout(); plt.savefig(f'{out}/equity.png')
