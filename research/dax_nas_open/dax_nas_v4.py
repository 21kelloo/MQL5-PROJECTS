"""GER40 last-X-candle breakout -> NAS100 09:29 NY (SPEC_v4.md). Usage: python3 dax_nas_v4.py DUKA_DIR OUTDIR"""
import sys, numpy as np, pandas as pd
duka, out = sys.argv[1], sys.argv[2]
G = pd.read_pickle(f'{duka}/GER40_M1L_bidask.pkl'); N = pd.read_pickle(f'{duka}/US100_M1A_bidask.pkl')
G = G[~G.index.duplicated()].sort_index(); N = N[~N.index.duplicated()].sort_index()
Gb = G[['open', 'high', 'low', 'close']].copy(); Gb.index = Gb.index.tz_localize('UTC').tz_convert('Europe/Berlin')
def utc(d, h, m, tz): return pd.Timestamp(d.year, d.month, d.day, h, m, tz=tz).tz_convert('UTC')
def px(t, col):
    t = t.tz_localize(None); i = N.index.searchsorted(t)
    return np.nan if i >= len(N) or (N.index[i] - t) > pd.Timedelta(minutes=2) else N[col].iat[i]
SIG = {}
for nm, f, X in (('M15 X=4', '15min', 4), ('M15 X=8', '15min', 8), ('H1 X=4', '60min', 4)):
    c = Gb.resample(f, label='left', closed='left').agg({'open': 'first', 'high': 'max', 'low': 'min', 'close': 'last'}).dropna()
    hh = c.high.shift(1).rolling(X).max(); ll = c.low.shift(1).rolling(X).min()
    c['s'] = np.where(c.close > hh, 1, np.where(c.close < ll, -1, 0)); c['end'] = (c.index + pd.Timedelta(f)).tz_convert('UTC')
    SIG[nm] = c
rows = []
for d in pd.bdate_range('2013-10-01', '2026-10-30'):
    t0 = pd.Timestamp(d.year, d.month, d.day, 9, 0, tz='Europe/Berlin'); te = utc(d, 9, 25, 'America/New_York')
    r = dict(day=d)
    for nm, c in SIG.items():
        w = c.loc[t0:t0 + pd.Timedelta(hours=8)]; w = w[(w.end <= te) & (w.s != 0)]
        r[nm] = w.s.iat[0] if len(w) else 0
    for k, (h, m) in (('e', (9, 29)), ('x30', (10, 0)), ('x60', (10, 30))):
        t = utc(d, h, m, 'America/New_York'); r[k + 'b'] = px(t, 'open'); r[k + 'a'] = px(t, 'open_ask')
    rows.append(r)
D = pd.DataFrame(rows).set_index('day').dropna(); D.to_csv(f'{out}/v4_daily.csv')
per = np.where(D.index < '2020-01-01', '2013-10..2019', '2020..2026-10')
def leg(sv, x):
    ent = D.ea if sv > 0 else D.eb; ext = D[x + 'b'] if sv > 0 else D[x + 'a']; return sv * (ext - ent) / ent * 100
def st(r):
    r = r.dropna(); return dict(n=len(r), win=round((r > 0).mean() * 100, 1), PF=round(r[r > 0].sum() / -r[r <= 0].sum(), 2),
                                avg_pct=round(r.mean(), 4), t=round(r.mean() / r.std() * np.sqrt(len(r)), 2), total_pct=round(r.sum(), 1))
rows = []
for nm in SIG:
    for x in ('x30', 'x60'):
        L, S = leg(1, x), leg(-1, x); s = D[nm]
        both = pd.concat([L[s == 1], S[s == -1]])
        for p in ('2013-10..2019', '2020..2026-10'):
            m = per == p; mi = D.index[m]
            for side, r, ctl in (('ALL', both[both.index.isin(mi)], L[m]), ('LONG', L[m & (s == 1).values], L[m]), ('SHORT', S[m & (s == -1).values], S[m])):
                rows.append(dict(variant=f'{nm}, exit {x[1:]}m', side=side, period=p, skipped=int((s[m] == 0).sum()), **st(r),
                                 every_day_avg=st(ctl)['avg_pct'], every_day_PF=st(ctl)['PF']))
T = pd.DataFrame(rows); T.to_csv(f'{out}/v4_summary.csv', index=False)
pd.set_option('display.width', 250); pd.set_option('display.max_rows', 100); print(T.to_string(index=False))
ok = T.groupby(['variant', 'side']).apply(lambda g: bool(((g.PF >= 1.10) & (g.avg_pct > 0) & (g.avg_pct > g.every_day_avg)).all()))
print('\nPASS:', list(ok[ok].index) or 'none')
