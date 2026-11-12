"""Summaries of the SAPSAN bid/ask M1 run (results/m1_*.pkl). Nothing here changes any strategy rule.
per_strategy.csv  : n, win %, PF, avg R, net R, R/yr, max DD per strategy (window A and B both listed)
per_year.csv      : net R per strategy per calendar year (by close date), 2020 .. 2026
vs_single.csv     : same strategy, overlap 2020-01-01 .. 2023-08-31, old single-price trades vs Dukascopy bid/ask
portfolio.csv     : portfolio metrics with the EA weights (window A for RJ/RG), daily R by close date
Prop rule (unchanged from the earlier study): target +10 %, max loss -10 %, daily limit -5 %, start every 7 days.
Usage: python3 summarize_ba.py"""
import os, glob, numpy as np, pandas as pd
R = os.environ.get('BA_RES', '/home/claude/fxresearch/sapsan/results/')
OLD = '/tmp/claude-0/-home-claude/23cfed6d-abb7-5b37-a534-9b5b5a3065a0/scratchpad/ac/port_trades.pkl'

T = pd.concat([pd.read_pickle(f) for f in sorted(glob.glob(R + 'm1_*.pkl'))], ignore_index=True)
T['open'] = pd.to_datetime(T.open); T['close'] = pd.to_datetime(T.close)
A0, A1 = T.open.min().normalize(), T.close.max().normalize()
YRS = (A1 - A0).days / 365.25


def pf(r):
    l = -r[r <= 0].sum(); return round(r[r > 0].sum() / l, 2) if l > 0 else np.inf


def mdd(r):
    e = np.cumsum(r); return round(float((np.maximum.accumulate(np.r_[0, e])[1:] - e).max()), 1) if len(r) else 0.0


def stats(g, yrs=YRS):
    r = g.sort_values('close').R.values
    return dict(n=len(r), win=round((r > 0).mean() * 100, 1), PF=pf(r), avgR=round(r.mean(), 3),
                netR=round(r.sum(), 1), R_yr=round(r.sum() / yrs, 1), maxDD=mdd(r))


per = pd.DataFrame([dict(strat=s, sym=m, **stats(g)) for (s, m), g in T.groupby(['strat', 'sym'])])
per.to_csv(R + 'per_strategy.csv', index=False)
yr = T.pivot_table(index='strat', columns=T.close.dt.year, values='R', aggfunc='sum').round(1)
yr.to_csv(R + 'per_year.csv')

# old single-price trades: same overlap window, both sides cut identically by open date
MAP = {'RJ': 'RJ', 'RG': 'RG', 'AC': 'AC', 'DC': 'DC', 'GS': 'GS', 'SD': 'SD', 'IBn': 'IB_NAS', 'IBs': 'IB_US500',
       'NO': 'NO', 'VB': 'VB', 'RB': 'RB'}
c0, c1 = pd.Timestamp('2020-01-01'), pd.Timestamp('2023-09-01'); oy = (c1 - c0).days / 365.25
rows = []
if os.path.exists(OLD):
    old = pd.read_pickle(OLD)
    for k, s in MAP.items():
        o = old[k]; o = o[(o.open >= c0) & (o.open < c1)]
        n = T[(T.strat == s) & (T.open >= c0) & (T.open < c1)]
        so, sn = stats(o, oy), stats(n, oy)
        rows.append(dict(strat=s, old_n=so['n'], new_n=sn['n'], old_PF=so['PF'], new_PF=sn['PF'],
                         old_R_yr=so['R_yr'], new_R_yr=sn['R_yr'], old_maxDD=so['maxDD'], new_maxDD=sn['maxDD']))
    pd.DataFrame(rows).to_csv(R + 'vs_single.csv', index=False)

W = {'Vantage (SD 0.5)': dict(RJ=1, RG=.5, AC=.5, DC=1, GS=.5, SD=.5, IB_NAS=1.5, IB_US500=1.5, NO=1, VB=1, RB=1, NM=.5),
     'BrightFunded (SD off)': dict(RJ=1, RG=.5, AC=.5, DC=1, GS=.5, SD=0, IB_NAS=1.5, IB_US500=1.5, NO=1, VB=1, RB=1, NM=.5)}
days = pd.date_range(A0, A1, freq='D')


def daily(w):
    s = pd.Series(0.0, index=days)
    for k, x in w.items():
        if x:
            g = T[T.strat == k]; s = s.add((g.R * x).groupby(g.close.dt.normalize()).sum(), fill_value=0)
    return s.reindex(days, fill_value=0)


def prop(d, risk, target=10, maxloss=10, daily_lim=5):
    x = d.values * risk; out = []
    for s in range(0, len(x) - 30, 7):
        eq = 0; res = None
        for j in range(s, len(x)):
            if x[j] <= -daily_lim: res = 'fail'; break
            eq += x[j]
            if eq <= -maxloss: res = 'fail'; break
            if eq >= target: res = ('pass', j - s); break
        if res: out.append(res)
    p = [r for r in out if r != 'fail']
    return f"{round(100 * len(p) / len(out))}% ({int(np.median([r[1] for r in p])) if p else '-'}d, {len(out)} starts)"


rng = np.random.default_rng(7); rows = []
for name, w in W.items():
    d = daily(w); eq = d.cumsum(); dd = eq - eq.cummax(); mo = d.resample('ME').sum()
    v = d.values; L = len(v); mc = []
    for _ in range(2000):
        st = rng.integers(0, L - 90, size=L // 90 + 1); e = np.cumsum(np.concatenate([v[s:s + 90] for s in st])[:L])
        mc.append(-(e - np.maximum.accumulate(e)).min())
    flat, pk, pt = 0, -1e9, days[0]
    for t, e in eq.items():
        if e > pk + 1e-9: flat = max(flat, (t - pt).days); pk, pt = e, t
    flat = max(flat, (days[-1] - pt).days)
    by = d.groupby(d.index.year).sum().round(1)
    rows.append({'portfolio': name, 'period': f'{A0.date()} .. {A1.date()}', 'R/yr': round(eq.iloc[-1] / YRS, 1),
                 'maxDD R': round(-dd.min(), 1), 'MC95 DD R': round(np.percentile(mc, 95), 1),
                 'worst day R': round(d.min(), 1), 'worst month R': round(mo.min(), 1),
                 'months +': f'{(mo > 0).mean() * 100:.0f}%', 'Sharpe': round(d.mean() / d.std() * np.sqrt(365), 2),
                 'longest flat d': flat, **{f'R {y}': r for y, r in by.items()},
                 'prop pass @0.5%': prop(d, .5), 'prop pass @0.25%': prop(d, .25)})
port = pd.DataFrame(rows).set_index('portfolio').T
port.to_csv(R + 'portfolio.csv')
pd.set_option('display.width', 250)
print(per.to_string(index=False)); print(yr.to_string()); 
if os.path.exists(R + 'vs_single.csv'): print(pd.read_csv(R + 'vs_single.csv').to_string(index=False))
print(port.to_string())
