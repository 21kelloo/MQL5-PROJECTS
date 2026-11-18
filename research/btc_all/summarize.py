"""Per-strategy stats on BTC + pass/fail (SPEC.md). Usage: python3 summarize.py RESULTS_DIR [FROM TO] -- R units per trade."""
import sys, numpy as np, pandas as pd
R = sys.argv[1]; A = sys.argv[2] if len(sys.argv) > 2 else '2020-01-01'; Z = sys.argv[3] if len(sys.argv) > 3 else '2026-11-01'
s = pd.read_csv(f'{R}/trades_sapsan_sd.csv.gz', parse_dates=['open', 'close'])[['open', 'close', 'R', 'strat']]
l = pd.read_csv(f'{R}/lh/trades_MINE+CAP.csv.gz', parse_dates=['open', 'close']); l = pd.DataFrame(dict(open=l.open, close=l.close, R=l.pct, strat='LH'))
c = pd.read_csv(f'{R}/ce50/trades.csv.gz', parse_dates=['day']); c = c[c.variant == 'MAIN']
c = pd.DataFrame(dict(open=c.day, close=c.day, R=c.R, strat='CE50'))
x = pd.concat([s, l, c], ignore_index=True); x = x[(x.open >= A) & (x.open < Z)]
mid = '2023-01-01'
def st(r, yrs):
    if len(r) == 0: return dict(n=0)
    w = r.R > 0; gl = -r.R[~w].sum(); eq = r.sort_values('open').R.cumsum(); dd = (eq.cummax().clip(lower=0) - eq).max()
    return dict(n=len(r), win=round(w.mean() * 100, 1), PF=round(r.R[w].sum() / gl, 2) if gl > 0 else np.inf, netR=round(r.R.sum(), 1),
                R_yr=round(r.R.sum() / yrs, 1), maxDD=round(dd, 1))
rows = []
yrs = (pd.Timestamp(Z) - pd.Timestamp(A)).days / 365.25
for k, g in x.groupby('strat'):
    a = st(g, yrs); y = g.groupby(g.open.dt.year).R.sum()
    e = g[g.open < mid].R.sum(); f = g[g.open >= mid].R.sum()
    hold = (g.close - g.open).median() if k != 'CE50' else pd.NaT
    ok = a.get('n', 0) > 0 and a['PF'] >= 1.10 and a['netR'] > 0 and (A >= mid or e > 0) and (Z <= mid or f > 0)
    rows.append(dict(strat=k, **a, years_pos=f'{(y > 0).sum()}/{len(y)}', R_first=round(e, 1), R_second=round(f, 1),
                     median_hold=str(hold)[:15], PASS=ok))
T = pd.DataFrame(rows).sort_values('PF', ascending=False); pd.set_option('display.width', 250); print(T.to_string(index=False))
T.to_csv(f'{R}/summary_{A[:4]}_{Z[:4]}.csv', index=False)
print('\nby year (R):'); print(x.pivot_table(index='strat', columns=x.open.dt.year, values='R', aggfunc='sum').round(1).to_string())
