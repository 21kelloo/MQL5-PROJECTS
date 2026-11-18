"""GER40 opening direction -> NAS100 (rules: SPEC.md). Dukascopy M1 BID+ASK (UTC pickles from build scripts).
Usage: python3 dax_nas.py DUKA_DIR OUTDIR"""
import os, sys, numpy as np, pandas as pd
duka, out = sys.argv[1], sys.argv[2]; os.makedirs(out, exist_ok=True)
G = pd.read_pickle(f'{duka}/GER40_M1L_bidask.pkl'); N = pd.read_pickle(f'{duka}/US100_M1A_bidask.pkl')
G = G[~G.index.duplicated()].sort_index(); N = N[~N.index.duplicated()].sort_index()
A, B = pd.Timestamp('2013-10-01'), pd.Timestamp('2026-10-31')


def px(df, t_utc, col, tol=2):
    """Open price of the first M1 bar at or after t (within tol minutes)."""
    i = df.index.searchsorted(t_utc)
    if i >= len(df) or (df.index[i] - t_utc) > pd.Timedelta(minutes=tol): return np.nan
    return df[col].iat[i]


rows = []
for d in pd.bdate_range(A, B - pd.Timedelta(days=1)):
    ber = lambda h, m: pd.Timestamp(d.year, d.month, d.day, h, m, tz='Europe/Berlin').tz_convert('UTC').tz_localize(None)
    ny = lambda h, m: pd.Timestamp(d.year, d.month, d.day, h, m, tz='America/New_York').tz_convert('UTC').tz_localize(None)
    r = dict(day=d)
    g0, g30, g60 = px(G, ber(9, 0), 'open'), px(G, ber(9, 30), 'open'), px(G, ber(10, 0), 'open')
    if np.isnan(g0) or np.isnan(g30) or np.isnan(g60): continue
    r.update(g30=g30 - g0, g60=g60 - g0)
    for k, t in (('n0', ber(9, 0)), ('n30', ber(9, 30)), ('n60', ber(10, 0)), ('n90', ber(10, 30)), ('n120', ber(11, 0)),
                 ('ny0', ny(9, 30)), ('ny30', ny(10, 0)), ('ny60', ny(10, 30))):
        r[k + 'b'] = px(N, t, 'open'); r[k + 'a'] = px(N, t, 'open_ask')
    rows.append(r)
D = pd.DataFrame(rows).set_index('day'); D.to_csv(f'{out}/daily_prices.csv')
print('days', len(D), flush=True)
per = lambda x: np.where(x.index < '2020-01-01', '2013-10..2019', '2020..2026-10')
mid = lambda k: (D[k + 'b'] + D[k + 'a']) / 2

# ---- facts
F = []
for w, gk, n_end, after_s, after_e in ((30, 'g30', 'n30', 'n30', 'n60'), (60, 'g60', 'n60', 'n60', 'n120')):
    nsame = mid(n_end) - mid('n0'); nafter = mid(after_e) - mid(after_s)
    for p in ('2013-10..2019', '2020..2026-10'):
        m = (per(D) == p) & D[gk].ne(0) & nsame.notna() & nafter.notna()
        F.append(dict(window=f'09:00-{"09:30" if w == 30 else "10:00"} Frankfurt', period=p, days=int(m.sum()),
                      same_sign_same_time=round((np.sign(D[gk][m]) == np.sign(nsame[m])).mean() * 100, 1),
                      next_window_same_sign=round((np.sign(D[gk][m]) == np.sign(nafter[m])).mean() * 100, 1),
                      next_window_up_share=round((nafter[m] > 0).mean() * 100, 1)))
F = pd.DataFrame(F); F.to_csv(f'{out}/facts.csv', index=False); pd.set_option('display.width', 220); print(F.to_string(index=False))


# ---- trades
def trade(sig, e, x):
    """sig +1/-1, e/x = entry / exit keys. Buy at ASK, sell at BID; exit at the other side. Returns % net."""
    ent = np.where(sig > 0, D[e + 'a'], D[e + 'b']); ext = np.where(sig > 0, D[x + 'b'], D[x + 'a'])
    return pd.Series(sig * (ext - ent) / ent * 100, index=D.index)


def st(r):
    r = r.dropna(); w = r[r > 0].sum(); l = -r[r <= 0].sum()
    return dict(n=len(r), win=round((r > 0).mean() * 100, 1), PF=round(w / l, 2) if l > 0 else np.nan,
                avg_pct=round(r.mean(), 4), t=round(r.mean() / r.std() * np.sqrt(len(r)), 2), total_pct=round(r.sum(), 1))
V = {'A 30m signal, hold 30m': ('g30', 'n30', 'n60', 'n0'), 'A 30m signal, hold 60m': ('g30', 'n30', 'n90', 'n0'),
     'A 60m signal, hold 30m': ('g60', 'n60', 'n90', 'n0'), 'A 60m signal, hold 60m': ('g60', 'n60', 'n120', 'n0'),
     'B 60m signal, NY 09:30 hold 30m': ('g60', 'ny0', 'ny30', None), 'B 60m signal, NY 09:30 hold 60m': ('g60', 'ny0', 'ny60', None)}
rows = []; allr = {}
for name, (gk, e, x, n0) in V.items():
    sig = np.sign(D[gk]).where(D[gk] != 0)
    r_g = trade(sig.fillna(0), e, x).where(sig.notna())
    r_l = trade(pd.Series(1.0, index=D.index), e, x)
    nown = (mid(e) - mid(n0)) if n0 else (mid('ny0') - mid('n60'))
    s_n = np.sign(nown).where(nown != 0)
    r_n = trade(s_n.fillna(0), e, x).where(s_n.notna())
    allr[name] = r_g
    for p in ('2013-10..2019', '2020..2026-10'):
        m = per(D) == p
        a, b, c = st(r_g[m]), st(r_l[m]), st(r_n[m])
        rows.append(dict(variant=name, period=p, **a, longonly_avg=b['avg_pct'], longonly_PF=b['PF'], nasown_avg=c['avg_pct'], nasown_PF=c['PF']))
T = pd.DataFrame(rows); T.to_csv(f'{out}/trades_summary.csv', index=False); print('\n', T.to_string(index=False))
pd.DataFrame(allr).to_csv(f'{out}/trade_returns.csv')
ok = T.groupby('variant').apply(lambda g: bool(((g.PF >= 1.10) & (g.avg_pct > 0) & (g.avg_pct > g.longonly_avg)).all()))
print('\nPASS:', ', '.join(ok[ok].index) or 'none')
print('\nby year (GER40 signal, % total):\n', pd.DataFrame(allr).groupby(D.index.year).sum().round(1).T.to_string())
