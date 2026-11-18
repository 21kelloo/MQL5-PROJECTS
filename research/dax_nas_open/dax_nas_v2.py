"""GER40 opening-range break -> NAS100 at 09:25 NY (rules: SPEC_v2.md). Usage: python3 dax_nas_v2.py DUKA_DIR OUTDIR"""
import os, sys, numpy as np, pandas as pd
duka, out = sys.argv[1], sys.argv[2]; os.makedirs(out, exist_ok=True)
G = pd.read_pickle(f'{duka}/GER40_M1L_bidask.pkl'); N = pd.read_pickle(f'{duka}/US100_M1A_bidask.pkl')
G = G[~G.index.duplicated()].sort_index(); N = N[~N.index.duplicated()].sort_index()
GT = G.index.values; GH = G.high.values; GL = G.low.values
A, B = pd.Timestamp('2013-10-01'), pd.Timestamp('2026-10-31')


def utc(d, h, m, tz):
    return pd.Timestamp(d.year, d.month, d.day, h, m, tz=tz).tz_convert('UTC').tz_localize(None).to_datetime64()


def px(t, col, tol=2):
    i = N.index.searchsorted(t)
    if i >= len(N) or (N.index[i] - t) > pd.Timedelta(minutes=tol): return np.nan
    return N[col].iat[i]


RANGES = {'09:00-09:15': (9, 15), '09:00-09:30': (9, 30), '09:00-10:00': (10, 0)}
rows = []
for d in pd.bdate_range(A, B - pd.Timedelta(days=1)):
    t0 = utc(d, 9, 0, 'Europe/Berlin'); te = utc(d, 9, 25, 'America/New_York')
    r = dict(day=d)
    for k, (h, m) in RANGES.items():
        t1 = utc(d, h, m, 'Europe/Berlin')
        a, b, c = np.searchsorted(GT, t0), np.searchsorted(GT, t1), np.searchsorted(GT, te)
        sig = np.nan
        if b - a >= 5 and GT[a] - t0 <= np.timedelta64(2, 'm'):
            hi, lo = GH[a:b].max(), GL[a:b].min(); sig = 0.0
            up = np.nonzero(GH[b:c] > hi)[0]; dn = np.nonzero(GL[b:c] < lo)[0]
            fu = up[0] if len(up) else 10**9; fd = dn[0] if len(dn) else 10**9
            if fu < fd: sig = 1.0
            elif fd < fu: sig = -1.0
        r[k] = sig
    for k, (h, m) in (('e', (9, 25)), ('x30', (10, 0)), ('x60', (10, 30))):
        t = utc(d, h, m, 'America/New_York'); r[k + 'b'] = px(t, 'open'); r[k + 'a'] = px(t, 'open_ask')
    rows.append(r)
D = pd.DataFrame(rows).set_index('day').dropna(subset=['eb', 'ea', 'x30b', 'x30a', 'x60b', 'x60a'])
D = D.dropna(subset=list(RANGES)); D.to_csv(f'{out}/v2_daily.csv')
per = np.where(D.index < '2020-01-01', '2013-10..2019', '2020..2026-10')


def ret(sig, x):
    ent = np.where(sig > 0, D.ea, D.eb); ext = np.where(sig > 0, D[x + 'b'], D[x + 'a'])
    return pd.Series(sig * (ext - ent) / ent * 100, index=D.index)


def st(r):
    r = r.dropna(); w = r[r > 0].sum(); l = -r[r <= 0].sum()
    return dict(n=len(r), win=round((r > 0).mean() * 100, 1), PF=round(w / l, 2), avg_pct=round(r.mean(), 4),
                t=round(r.mean() / r.std() * np.sqrt(len(r)), 2), total_pct=round(r.sum(), 1))


rows = []; allr = {}
mid = lambda k: (D[k + 'b'] + D[k + 'a']) / 2
for k in RANGES:
    for x, xl in (('x30', '30m'), ('x60', '60m')):
        s = D[k]; tr = s != 0
        r = ret(s.where(tr, 1.0), x).where(tr); lo = ret(pd.Series(1.0, index=D.index), x)
        move = mid(x) - mid('e'); follow = (np.sign(move) == s)
        name = f'range {k}, exit {xl}'; allr[name] = r
        for p in ('2013-10..2019', '2020..2026-10'):
            m = per == p
            a = st(r[m]); b = st(lo[m])
            rows.append(dict(variant=name, period=p, skipped=int((~tr[m]).sum()), **a,
                             nas_follows_pct=round(follow[m & tr].mean() * 100, 1),
                             longonly_avg=b['avg_pct'], longonly_PF=b['PF']))
T = pd.DataFrame(rows); T.to_csv(f'{out}/v2_summary.csv', index=False)
pd.set_option('display.width', 250); print(T.to_string(index=False))
ok = T.groupby('variant').apply(lambda g: bool(((g.PF >= 1.10) & (g.avg_pct > 0) & (g.avg_pct > g.longonly_avg)).all()))
print('\nPASS:', ', '.join(ok[ok].index) or 'none')
Y = pd.DataFrame(allr); Y.to_csv(f'{out}/v2_trade_returns.csv')
print('\nby year (% total):\n', Y.groupby(Y.index.year).sum().round(1).T.to_string())
