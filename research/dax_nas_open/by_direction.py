"""Longs / shorts split of the v1-v3 variants (post-hoc breakdown, asked by the user after seeing the results).
Control: the same-direction trade on EVERY day (always long / always short), same times."""
import numpy as np, pandas as pd
R = 'results'
def leg(D, e, x, s):
    ent = np.where(s > 0, D[e + 'a'], D[e + 'b']); ext = np.where(s > 0, D[x + 'b'], D[x + 'a'])
    return pd.Series(s * (ext - ent) / ent * 100, index=D.index)
V = []
d1 = pd.read_csv(f'{R}/daily_prices.csv', index_col=0, parse_dates=True)
for nm, g, e, x in (('v1 A 30m sig, hold 30m', 'g30', 'n30', 'n60'), ('v1 A 30m sig, hold 60m', 'g30', 'n30', 'n90'),
                    ('v1 A 60m sig, hold 30m', 'g60', 'n60', 'n90'), ('v1 A 60m sig, hold 60m', 'g60', 'n60', 'n120'),
                    ('v1 B 60m sig, NY0930 hold 30m', 'g60', 'ny0', 'ny30'), ('v1 B 60m sig, NY0930 hold 60m', 'g60', 'ny0', 'ny60')):
    V.append((nm, d1, np.sign(d1[g]), e, x))
d2 = pd.read_csv(f'{R}/v2_daily.csv', index_col=0, parse_dates=True)
for k in ('09:00-09:15', '09:00-09:30', '09:00-10:00'):
    for x in ('x30', 'x60'): V.append((f'v2 range {k}, exit {x[1:]}m', d2, d2[k], 'e', x))
d3 = pd.read_csv(f'{R}/v3_daily.csv', index_col=0, parse_dates=True)
for c in ('c15', 'c30'):
    for x in ('x15', 'x30'): V.append((f'v3 candle {c[1:]}m, hold {x[1:]}m', d3, d3[c], 'e', x))
def st(r):
    r = r.dropna(); return len(r), round((r > 0).mean() * 100, 1), round(r[r > 0].sum() / -r[r <= 0].sum(), 2), round(r.mean(), 4), round(r.mean() / r.std() * np.sqrt(len(r)), 2)
rows = []
for nm, D, s, e, x in V:
    per = np.where(D.index < '2020-01-01', '2013-10..2019', '2020..2026-10')
    for side, sv in (('LONG', 1.0), ('SHORT', -1.0)):
        r = leg(D, e, x, pd.Series(sv, index=D.index))
        for p in ('2013-10..2019', '2020..2026-10'):
            m = (per == p) & (s == sv).values; a = st(r[m]); c = st(r[per == p])
            rows.append(dict(variant=nm, side=side, period=p, n=a[0], win=a[1], PF=a[2], avg_pct=a[3], t=a[4],
                             every_day_avg=c[3], every_day_PF=c[2]))
T = pd.DataFrame(rows); T.to_csv(f'{R}/by_direction.csv', index=False)
pd.set_option('display.width', 250); pd.set_option('display.max_rows', 200); print(T.to_string(index=False))
ok = T.groupby(['variant', 'side']).apply(lambda g: bool(((g.PF >= 1.10) & (g.avg_pct > 0) & (g.avg_pct > g.every_day_avg)).all()))
print('\nPASS:', list(ok[ok].index) or 'none')
