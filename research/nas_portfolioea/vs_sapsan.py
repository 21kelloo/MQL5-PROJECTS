"""Correlation with SAPSAN 1.20 + LH 2.5X and the effect of adding each NAS PortfolioEA strategy at weight 1
(report only; none passed the SPEC mark). Usage: python3 vs_sapsan.py REPO_ROOT OUTDIR"""
import sys, glob, numpy as np, pandas as pd
root, out = sys.argv[1], sys.argv[2]
W = {'RJ': 1, 'RG': 0.5, 'AC': 0.5, 'DC': 1, 'GS': 0.5, 'IB_NAS': 1.5, 'IB_US500': 1.5, 'NO': 1, 'VB': 1, 'RB': 1, 'NM': 0.5}
A, B = '2013-10-01', '2026-10-30'; days = pd.bdate_range(A, B)
s = pd.concat([pd.read_csv(f, parse_dates=['open', 'close']) for f in glob.glob(f'{root}/research/sapsan_bidask/results_2013/trades_m1l_*.csv')], ignore_index=True)
s = s[s.strat.isin(W)]; s['wR'] = s.R * s.strat.map(W)
l = pd.read_csv(f'{root}/research/goldx9_presets/results/trades_MINE+CAP.csv.gz', parse_dates=['open', 'close']); l['wR'] = l.pct * 2.5
n = pd.read_csv(f'{out}/trades.csv.gz', parse_dates=['open', 'close']); n['wR'] = n.R
g = lambda x: x[(x.close >= A) & (x.close < '2026-10-31')].groupby(x.close.dt.normalize()).wR.sum().reindex(days, fill_value=0.0)
base = g(s) + g(l)


def st(d):
    e = d.cumsum(); yrs = (d.index[-1] - d.index[0]).days / 365.25; dd = float((e.cummax() - e).max())
    return dict(R_yr=round(d.sum() / yrs, 1), maxDD_R=round(dd, 1), ret_DD=round(d.sum() / yrs / dd, 2),
                sharpe=round(d.mean() / d.std() * np.sqrt(252), 2), days_le_m5R=int((d <= -5).sum()))
rows = []
for per, a, b in (('2013-10..2026-10', A, B), ('2013-10..2019', A, '2019-12-31'), ('2020..2026-10', '2020-01-01', B)):
    rows.append(dict(period=per, plan='SAPSAN 1.20 + LH 2.5X', **st(base[a:b])))
    for k in sorted(n.strat.unique()):
        d = g(n[n.strat == k]); rows.append(dict(period=per, plan=f'+ {k}', corr=round(d[a:b].corr(base[a:b]), 2), **st((base + d)[a:b])))
T = pd.DataFrame(rows); T.to_csv(f'{out}/vs_sapsan.csv', index=False); pd.set_option('display.width', 200); print(T.to_string(index=False))
