"""Four curves, Oct 2013 - Oct 2026, % of starting balance (not compounded), SAPSAN at 0.5 % per R. Existing trades only.
 1 SAPSAN alone   2 Liquidity Hunter 2X (nine strategies = 2 R = 1 %, 5 R cap)   3 Liquidity Hunter, influencer risk
 4 SAPSAN + Liquidity Hunter 2X.   Also: 1X / 1.5X / 2X table in R.   Usage: python3 four_curves.py REPO_ROOT OUTDIR"""
import sys, glob, numpy as np, pandas as pd
import matplotlib; matplotlib.use('Agg'); import matplotlib.pyplot as plt
root, out = sys.argv[1], sys.argv[2]; SR = 0.5
W = {'RJ': 1, 'RG': 0.5, 'AC': 0.5, 'DC': 1, 'GS': 0.5, 'SD': 0, 'IB_NAS': 1.5, 'IB_US500': 1.5, 'NO': 1, 'VB': 1, 'RB': 1, 'NM': 0.5}
A, B = '2013-10-01', '2026-10-30'
s = pd.concat([pd.read_csv(f, parse_dates=['open', 'close']) for f in glob.glob(f'{root}/research/sapsan_bidask/results_2013/trades_m1l_*.csv')])
s = s[s.strat.isin(W)]; s['wR'] = s.R * s.strat.map(W)
days = pd.bdate_range(A, B)
def daily(x, col): x = x[(x.close >= A) & (x.close < '2026-10-31')]; return x.groupby(x.close.dt.normalize())[col].sum().reindex(days, fill_value=0.0)
dS = daily(s, 'wR')                                                                    # R
dL = daily(pd.read_csv(f'{root}/research/goldx9_presets/results/trades_MINE+CAP.csv.gz', parse_dates=['open', 'close']), 'pct')  # R (1R=1%)
dI = daily(pd.read_csv(f'{root}/research/goldx9_presets/results/trades_INFL+CAP.csv.gz', parse_dates=['open', 'close']), 'pct')  # %

def st(d):
    e = d.cumsum(); yrs = (d.index[-1] - d.index[0]).days / 365.25; dd = float((e.cummax() - e).max())
    return dict(per_yr=round(d.sum() / yrs, 1), maxDD=round(dd, 1), ret_DD=round(d.sum() / yrs / dd, 2),
                sharpe=round(d.mean() / d.std() * np.sqrt(252), 2), worst_day=round(d.min(), 2))
# table in R: 1X / 1.5X / 2X
rows = []
for per, a, b in (('2013-10..2026-10', A, B), ('2013-10..2019', A, '2019-12-31'), ('2020..2026-10', '2020-01-01', B)):
    for m in (0, 1, 1.5, 2):
        d = (dS + m * dL)[a:b]
        r = st(d); r.update(plan='SAPSAN alone' if m == 0 else f'SAPSAN + LH {m:g}X', period=per,
                            days_le_m5R=int((d <= -5).sum())); rows.append(r)
T = pd.DataFrame(rows)[['period', 'plan', 'per_yr', 'maxDD', 'ret_DD', 'sharpe', 'worst_day', 'days_le_m5R']]
T.to_csv(f'{out}/multiplier_table_R.csv', index=False); pd.set_option('display.width', 200); print(T.to_string(index=False))
# four curves in %
C = {'SAPSAN alone': dS * SR, 'Liquidity Hunter 2X (your risk)': 2 * dL * SR,
     'Liquidity Hunter, influencer risk': dI, 'SAPSAN + Liquidity Hunter 2X': (dS + 2 * dL) * SR}
rows = [dict(series=k, **st(v)) for k, v in C.items()]
P = pd.DataFrame(rows); P.to_csv(f'{out}/four_curves_pct.csv', index=False); print('\n', P.to_string(index=False))
fig, ax = plt.subplots(figsize=(13, 7), dpi=120)
for (k, v), c, lw in zip(C.items(), ['#d97706', '#16a34a', '#dc2626', '#1f6feb'], [1.4, 1.4, 1.4, 2.2]):
    r = P[P.series == k].iloc[0]
    ax.plot(v.index, v.cumsum(), c=c, lw=lw, label=f'{k}:  {r.per_yr} %/yr, max DD {r.maxDD} %')
ax.axhline(0, c='k', lw=.6); ax.grid(alpha=.25); ax.legend(loc='upper left', fontsize=10)
ax.set_ylabel('% of starting balance, not compounded (closed trades)')
ax.set_title('Oct 2013 - Oct 2026, Dukascopy bid/ask. SAPSAN at 0.5 % per R (BrightFunded weights). '
             'LH 2X = nine strategies risk 2R = 1 % together, 5R cap. Influencer = meter 30, divisor 6, 2.5 % cap', fontsize=9)
plt.tight_layout(); plt.savefig(f'{out}/equity_four_curves.png')
