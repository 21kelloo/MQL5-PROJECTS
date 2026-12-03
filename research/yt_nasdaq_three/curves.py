"""Equity curves requested 2026-12-03. Usage: python3 curves.py PATH_TO_TICKMILL_trades.pkl"""
import sys, numpy as np, pandas as pd
import matplotlib; matplotlib.use('Agg'); import matplotlib.pyplot as plt
OUT = 'results'
t = pd.read_pickle(sys.argv[1]); t = t[~t.tag.str.startswith('LH')].sort_values('close').reset_index(drop=True)
t['eq_before'] = 100000.0 + t.net.cumsum().shift(1).fillna(0.0)
base = (t[t.tag == 'VB_v4'].risk / t[t.tag == 'VB_v4'].eq_before).median()
d = t.groupby(t.close.dt.normalize()).net.sum()
days = pd.bdate_range(d.index.min(), '2026-11-18'); d = d.reindex(days, fill_value=0.0)
ret = d / (100000.0 + d.cumsum()).shift(1).fillna(100000.0)
R = {k: pd.read_csv(f'{OUT}/trades_{k}.csv', parse_dates=['day']).groupby('day').R.sum().reindex(days, fill_value=0.0) for k in ('B', 'C')}
def eq(r, start=None):
    r = r if start is None else r[r.index >= start]
    return 100000.0 * np.exp(np.log1p(r).cumsum())
def ddtxt(e): return f"{100*(1 - e / e.cummax()).max():.1f}%"
money = matplotlib.ticker.FuncFormatter(lambda v, p: f'\\${v:,.0f}')
fig, ax = plt.subplots(3, 1, figsize=(13, 15))
# 1: B and C alone in 2026 (R)
for k, col, nm in (('B', '#1f77b4', 'B: 5-min candle, 10% ATR stop'), ('C', '#d62728', 'C: noise band')):
    c = R[k][R[k].index >= '2026-01-01'].cumsum()
    ax[0].plot(c.index, c.values, color=col, lw=1.6, label=f'{nm}  ({c.iloc[-1]:+.1f} R)')
ax[0].axhline(0, color='grey', lw=0.6); ax[0].set_ylabel('Cumulative R'); ax[0].legend(loc='upper left'); ax[0].grid(alpha=0.3)
ax[0].set_title('2026 (Jan 1 to Nov 18): B and C on their own, MNQ, 1 R per trade after costs')
# 2: SAPSAN alone 2026
e = eq(ret, '2026-01-01')
ax[1].plot(e.index, e.values, color='black', lw=1.6, label=f'SAPSAN alone  ({100*(e.iloc[-1]/100000-1):+.1f}%, max DD {ddtxt(e)})')
ax[1].axhline(100000, color='grey', lw=0.6); ax[1].yaxis.set_major_formatter(money); ax[1].legend(loc='upper left'); ax[1].grid(alpha=0.3)
ax[1].set_title('2026 (Jan 1 to Nov 18): SAPSAN alone, Tickmill backtest without LH, \\$100k start')
# 3: from 2020
for lab, r, col in (('SAPSAN alone', ret, 'black'), ('SAPSAN + B', ret + base * R['B'], '#1f77b4'),
                    ('SAPSAN + C', ret + base * R['C'], '#d62728'), ('SAPSAN + B + C', ret + base * (R['B'] + R['C']), '#2ca02c')):
    e = eq(r)
    ax[2].plot(e.index, e.values, color=col, lw=1.3, label=f'{lab}  (\\${e.iloc[-1]:,.0f}, max DD {ddtxt(e)})')
ax[2].set_yscale('log'); ax[2].yaxis.set_major_formatter(money); ax[2].legend(loc='upper left'); ax[2].grid(alpha=0.3, which='both')
ax[2].set_title(f'2020 to Nov 2026: \\$100k compounding, B and C added at SAPSAN base risk ({100*base:.3f}% per R), log scale')
plt.tight_layout(); plt.savefig(f'{OUT}/equity_curves.png', dpi=130)
