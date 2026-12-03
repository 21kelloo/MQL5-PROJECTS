"""SPEC.md portfolio test: SAPSAN (latest Tickmill MT5 backtest, no LH) + each passing strategy.
Usage: python3 portfolio.py PATH_TO_TICKMILL_trades.pkl   (parsed MT5 report, columns tag/symbol/open/close/net/risk; kept local)"""
import sys, numpy as np, pandas as pd
from yt3 import uw
OUT = 'results'
t = pd.read_pickle(sys.argv[1]); t = t[~t.tag.str.startswith('LH')].sort_values('close').reset_index(drop=True)
t['eq_before'] = 100000.0 + t.net.cumsum().shift(1).fillna(0.0)
base = (t[t.tag == 'VB_v4'].risk / t[t.tag == 'VB_v4'].eq_before).median()
print(f'SAPSAN base risk per R (median VB risk / equity): {100*base:.3f} %')
d = t.groupby(t.close.dt.normalize()).net.sum()
days = pd.bdate_range(d.index.min(), '2026-11-18'); d = d.reindex(days, fill_value=0.0)
eq = 100000.0 + d.cumsum(); ret = d / eq.shift(1).fillna(100000.0)
vb = t[t.tag == 'VB_v4']; vbR = (vb.net / vb.risk).groupby(vb.close.dt.normalize()).sum().reindex(days, fill_value=0.0)
new = {k: pd.read_csv(f'{OUT}/trades_{k}.csv', parse_dates=['day']) for k in ('A', 'B', 'C')}
newR = {k: v.groupby('day').R.sum().reindex(days, fill_value=0.0) for k, v in new.items()}
def curve(r): return np.log1p(r).cumsum()
rows = []
for lab, add in (('SAPSAN alone', 0), ('+ A ORB5 paper', newR['A']), ('+ B ORB5 wide stop', newR['B']), ('+ C noise band', newR['C']),
                 ('+ B and C', newR['B'] + newR['C'])):
    r = ret + base * add; c = curve(r)
    dd = 1 - np.exp(c - c.cummax())
    rows.append(dict(portfolio=lab, **uw(np.log1p(r)), max_dd_pct=round(100 * dd.max(), 1), cagr_pct=round(100 * (np.exp(c.iloc[-1]) ** (252 / len(c)) - 1), 1),
                     sharpe=round(r.mean() / r.std() * np.sqrt(252), 2)))
P = pd.DataFrame(rows); P.to_csv(f'{OUT}/portfolio.csv', index=False)
pd.set_option('display.width', 200); print(P.to_string(index=False))
print('daily correlation with Vault Break (R):', {k: round(np.corrcoef(v, vbR)[0, 1], 2) for k, v in newR.items()},
      '| with SAPSAN:', {k: round(np.corrcoef(v, ret)[0, 1], 2) for k, v in newR.items()}, '| B vs C:', round(np.corrcoef(newR['B'], newR['C'])[0, 1], 2))
