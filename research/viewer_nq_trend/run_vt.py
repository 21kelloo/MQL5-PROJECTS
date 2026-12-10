"""All SPEC runs for the viewer Nasdaq trend strategy -> results/summary.json + figures."""
import sys, os, json, time, itertools, numpy as np, pandas as pd
import matplotlib; matplotlib.use('Agg'); import matplotlib.pyplot as plt
sys.path.insert(0, os.path.join(os.path.dirname(__file__), '..', '_common'))
import vt, rstats as S
T0 = time.time(); OUT = vt.OUT; RES = {}; W = {'OOS 2013-2019': ('2013-01-01', '2020-01-01'), 'IS 2020-2026': ('2020-01-01', '2026-11-01')}
cut = lambda t, w: t[(t.date >= W[w][0]) & (t.date < W[w][1])]
dcut = lambda d, w: d[(d >= W[w][0]) & (d < W[w][1])]


def block(t, days, boot=False):
    o = {w: S.summary(cut(t, w)) for w in W}
    if boot: 
        for w in W: o[w]['boot'] = S.boot(cut(t, w), dcut(days, w))
    return o

# 1+7 costs, trailing exit (base)
runs = {}
for slip in (0.0, 1.0, 2.0):
    t, d = vt.backtest('US100', slip=slip); runs[slip] = (t, d)
    RES[f'US100 trailing, spread+{slip:g}pt/fill'] = block(t, d, boot=(slip == 1.0))
t1, d1 = runs[1.0]; t1.to_csv(f'{OUT}/trades_US100_trailing_slip1.csv', index=False)
# 3 simple exit
tb_, db_ = vt.backtest('US100', trail=None, slip=1.0); RES['US100 simple exit (2ATR stop + 15:55), +1pt'] = block(tb_, db_, True)
# 4 other markets
other = {}
for m in ('US500', 'GER40'):
    for nm, tr in (('trailing', 'P'), ('simple exit', None)):
        t, d = vt.backtest(m, trail=tr, slip=1.0); other[(m, nm)] = t; RES[f'{m} {nm}, +1pt'] = block(t, d)
# EMA robustness
t, d = vt.backtest('US100', P=dict(ema=True), slip=1.0); RES['US100 trailing EMA16 instead of SMA, +1pt'] = block(t, d)
# 5 luck: same entries, random direction
dd = vt.prep('US100'); P = dict(vt.BASE); _, _, ATR = vt.signals(dd, P)
both = np.array([[vt.trade(dd, j, b, s, ATR, P, P['trail'], 1.0)[0] for s in (1, -1)] for j, b in zip(t1.j, t1.b)])
luck = {}
for w in W:
    m = ((t1.date >= W[w][0]) & (t1.date < W[w][1])).values; B = both[m]; real = t1.R.values[m].sum()
    pick = S.RNG.integers(0, 2, (1000, len(B))); sims = np.where(pick == 0, B[:, 0], B[:, 1]).sum(1)
    luck[w] = dict(real=round(real, 1), rand_median=round(float(np.median(sims)), 1), rand_p95=round(float(np.percentile(sims, 95)), 1),
                   rand_best=round(float(sims.max()), 1), pct_rand_beaten=round(100 * (sims < real).mean(), 1)); luck[w]['_sims'] = sims
RES['luck_random_direction_1000'] = {w: {k: v for k, v in luck[w].items() if k != '_sims'} for w in W}
# 6 grid 81
grid = []
for sma, brk, er, trl in itertools.product((12, 16, 20), (6, 8, 10), (0.30, 0.40, 0.50), (3.0, 3.5, 4.0)):
    t, d = vt.backtest('US100', P=dict(sma=sma, brk=brk, er=er, trail=trl), slip=1.0)
    grid.append(dict(sma=sma, brk=brk, er=er, trail=trl, **{w: round(cut(t, w).R.sum(), 1) for w in W}))
G = pd.DataFrame(grid); G.to_csv(f'{OUT}/grid81.csv', index=False)
RES['grid81'] = {w: dict(positive=int((G[w] > 0).sum()), of=81, worst=G[w].min(), median=G[w].median(), best=G[w].max()) for w in W}
RES['yearly_R_trailing_+1pt'] = S.yearly(t1)['sum'].to_dict()
RES['timing_seconds'] = round(time.time() - T0, 1)
json.dump(RES, open(f'{OUT}/summary.json', 'w'), indent=1, default=str)

# figures
fig, ax = plt.subplots(3, 1, figsize=(11, 12))
for t, lab, c in ((runs[0.0][0], 'trailing, spread only', '#9ecae1'), (t1, 'trailing, +1pt/fill', '#08519c'), (tb_, 'simple exit, +1pt/fill', '#e6550d')):
    ax[0].plot(pd.to_datetime(t.date), t.R.cumsum(), label=lab, color=c)
ax[0].axvspan(pd.Timestamp('2013-05-01'), pd.Timestamp('2020-01-01'), color='grey', alpha=.12, label='out of sample (author never tested)')
ax[0].axhline(0, color='k', lw=.6); ax[0].set_title('US100 viewer trend strategy - cumulative R (Dukascopy bid/ask)'); ax[0].legend(); ax[0].set_ylabel('R')
eq = 10_000 * np.cumprod(1 + 0.01 * t1.R.values); ax[1].plot(pd.to_datetime(t1.date), eq, color='#08519c')
ax[1].set_yscale('log'); ax[1].set_title('$10,000 at 1% risk per trade, compounding (trailing, +1pt/fill), 2013-2026'); ax[1].axvspan(pd.Timestamp('2013-05-01'), pd.Timestamp('2020-01-01'), color='grey', alpha=.12)
for (m, nm), t in other.items(): ax[2].plot(pd.to_datetime(t.date), t.R.cumsum(), label=f'{m} {nm}')
ax[2].plot(pd.to_datetime(t1.date), t1.R.cumsum(), label='US100 trailing', color='k', lw=1.2); ax[2].axhline(0, color='k', lw=.6)
ax[2].set_title('Same rules on other indices (+1pt/fill)'); ax[2].legend(); fig.tight_layout(); fig.savefig(f'{OUT}/equity.png', dpi=110)
fig, ax = plt.subplots(1, 3, figsize=(15, 4))
for i, w in enumerate(W):
    ax[i].hist(luck[w]['_sims'], 40, color='#bbb'); ax[i].axvline(luck[w]['real'], color='r', lw=2, label=f"real {luck[w]['real']}R")
    ax[i].set_title(f'Random direction x1000 - {w}'); ax[i].legend()
ax[2].hist([G[w] for w in W], 20, label=list(W)); ax[2].axvline(0, color='k'); ax[2].set_title('81-setting grid, net R'); ax[2].legend()
fig.tight_layout(); fig.savefig(f'{OUT}/luck_grid.png', dpi=110)
print(json.dumps({k: RES[k] for k in ('timing_seconds', 'luck_random_direction_1000', 'grid81')}, indent=1, default=str))
