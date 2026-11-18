"""GER40 first-candle colour -> NAS100 at 09:29 NY (rules: SPEC_v3.md). Usage: python3 dax_nas_v3.py DUKA_DIR OUTDIR"""
import os, sys, numpy as np, pandas as pd
duka, out = sys.argv[1], sys.argv[2]
G = pd.read_pickle(f'{duka}/GER40_M1L_bidask.pkl'); N = pd.read_pickle(f'{duka}/US100_M1A_bidask.pkl')
G = G[~G.index.duplicated()].sort_index(); N = N[~N.index.duplicated()].sort_index()
GT, GO, GC = G.index.values, G.open.values, G.close.values


def utc(d, h, m, tz): return pd.Timestamp(d.year, d.month, d.day, h, m, tz=tz).tz_convert('UTC').tz_localize(None).to_datetime64()
def px(t, col):
    i = N.index.searchsorted(t)
    return np.nan if i >= len(N) or (N.index[i] - t) > pd.Timedelta(minutes=2) else N[col].iat[i]


rows = []
for d in pd.bdate_range('2013-10-01', '2026-10-30'):
    t0 = utc(d, 9, 0, 'Europe/Berlin'); a = np.searchsorted(GT, t0)
    if a >= len(GT) or GT[a] - t0 > np.timedelta64(2, 'm'): continue
    r = dict(day=d)
    for k, m in (('c15', 15), ('c30', 30)):
        b = np.searchsorted(GT, utc(d, 9, m, 'Europe/Berlin'))
        r[k] = np.sign(GC[b - 1] - GO[a]) if b - a >= 5 else np.nan
    for k, (h, m) in (('e', (9, 29)), ('x15', (9, 44)), ('x30', (9, 59))):
        t = utc(d, h, m, 'America/New_York'); r[k + 'b'] = px(t, 'open'); r[k + 'a'] = px(t, 'open_ask')
    rows.append(r)
D = pd.DataFrame(rows).set_index('day').dropna(); D.to_csv(f'{out}/v3_daily.csv')
per = np.where(D.index < '2020-01-01', '2013-10..2019', '2020..2026-10')
ret = lambda s, x: pd.Series(s * (np.where(s > 0, D[x + 'b'], D[x + 'a']) - np.where(s > 0, D.ea, D.eb)) / np.where(s > 0, D.ea, D.eb) * 100, index=D.index)
def st(r):
    r = r.dropna(); return dict(n=len(r), win=round((r > 0).mean() * 100, 1), PF=round(r[r > 0].sum() / -r[r <= 0].sum(), 2),
                                avg_pct=round(r.mean(), 4), t=round(r.mean() / r.std() * np.sqrt(len(r)), 2), total_pct=round(r.sum(), 1))
rows = []; Y = {}
for c in ('c15', 'c30'):
    for x in ('x15', 'x30'):
        s = D[c]; r = ret(s.where(s != 0, 1.0), x).where(s != 0); lo = ret(pd.Series(1.0, index=D.index), x)
        nm = f'candle {c[1:]}m, hold {x[1:]}m'; Y[nm] = r
        for p in ('2013-10..2019', '2020..2026-10'):
            m = per == p; rows.append(dict(variant=nm, period=p, **st(r[m]), longonly_avg=st(lo[m])['avg_pct'], longonly_PF=st(lo[m])['PF']))
T = pd.DataFrame(rows); T.to_csv(f'{out}/v3_summary.csv', index=False); pd.set_option('display.width', 250); print(T.to_string(index=False))
ok = T.groupby('variant').apply(lambda g: bool(((g.PF >= 1.10) & (g.avg_pct > 0) & (g.avg_pct > g.longonly_avg)).all()))
print('\nPASS:', ', '.join(ok[ok].index) or 'none')
Y = pd.DataFrame(Y); Y.to_csv(f'{out}/v3_trade_returns.csv'); print(Y.groupby(Y.index.year).sum().round(1).T.to_string())
