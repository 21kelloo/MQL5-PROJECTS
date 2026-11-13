"""Summaries for the Gold X9 presets test (SPEC.md). Usage: python3 summarize.py RESULTS_DIR"""
import sys, numpy as np, pandas as pd
import matplotlib; matplotlib.use('Agg'); import matplotlib.pyplot as plt

out = sys.argv[1]
PER = (('2008-2019', '2008-01-01', '2020-01-01'), ('2020-2026', '2020-01-01', '2027-01-01'))


def load(name):
    x = pd.read_csv(f'{out}/trades_{name}.csv.gz', parse_dates=['open', 'close'])
    return x


def rstats(x):
    r = x.R.values
    if not len(r): return dict(n=0)
    e = np.cumsum(r); yrs = (x.close.max() - x.open.min()).days / 365.25
    y = x.groupby(x.close.dt.year).R.sum()
    w = x.why.value_counts(normalize=True) * 100
    return dict(n=len(r), win=round((r > 0).mean() * 100, 1), PF=round(r[r > 0].sum() / -r[r <= 0].sum(), 2),
                avgR=round(r.mean(), 3), netR=round(r.sum(), 1), R_yr=round(r.sum() / yrs, 1),
                maxDD_R=round(float((np.maximum.accumulate(np.r_[0, e])[1:] - e).max()), 1),
                yrs_pos=f'{(y > 0).sum()}/{len(y)}', med_hold_h=round(float(((x.close - x.open).dt.total_seconds() / 3600).median()), 1),
                **{f'%{k}': round(w.get(k, 0.0), 1) for k in ('target', 'stop', 'moved stop', 'salvage')})


def pstats(x):
    x = x.sort_values('close')
    day = x.groupby(x.close.dt.normalize()).pct.sum()
    e = day.cumsum(); yrs = (x.close.max() - x.open.min()).days / 365.25
    y = x.groupby(x.close.dt.year).pct.sum()
    return dict(trades=len(x), pct_yr=round(x.pct.sum() / yrs, 2), total_pct=round(x.pct.sum(), 1),
                maxDD_pct=round(float((np.maximum.accumulate(np.r_[0, e.values])[1:] - e.values).max()), 2),
                worst_day_pct=round(float(day.min()), 2), yrs_pos=f'{(y > 0).sum()}/{len(y)}')


solo = load('SOLO')
rows = []
for s, g in solo.groupby('strat'):
    for per, a, b in PER:
        rows.append(dict(strat=s, period=per, **rstats(g[(g.open >= a) & (g.open < b)])))
S = pd.DataFrame(rows); S.to_csv(f'{out}/solo_summary.csv', index=False)
pd.set_option('display.width', 250); pd.set_option('display.max_columns', 30)
print(S.to_string(index=False))
ok = S.groupby('strat').apply(lambda g: bool(((g.PF >= 1.10) & (g.netR > 0)).all()))
print('\nPASS (PF >= 1.10 and net R > 0 in both periods):', ', '.join(ok[ok].index) or 'none')
print('fail:', ', '.join(ok[~ok].index) or 'none')

# by year R per strategy
yr = solo.pivot_table(index=solo.close.dt.year, columns='strat', values='R', aggfunc='sum').round(1)
yr.to_csv(f'{out}/solo_R_by_year.csv'); print('\nR by year (SOLO)\n', yr.to_string())

prow = []; curves = {}
for name in ('SOLO', 'MINE+CAP', 'INFL+CAP'):
    x = solo if name == 'SOLO' else load(name)
    if name == 'SOLO': x = x.assign(pct=x.R * x.risk)            # = MINE (1R = 1 %, no cap)
    for per, a, b in (('2008-2026', '2008-01-01', '2027-01-01'),) + PER:
        prow.append(dict(run='MINE' if name == 'SOLO' else name, period=per, **pstats(x[(x.open >= a) & (x.open < b)])))
    curves['MINE (no cap)' if name == 'SOLO' else name] = x.sort_values('close').groupby(x.sort_values('close').close.dt.normalize()).pct.sum().cumsum()
    yy = x.groupby(x.close.dt.year).pct.sum().round(2)
    print(f'\n{name} % by year:', yy.to_dict())
Pt = pd.DataFrame(prow); Pt.to_csv(f'{out}/portfolio_summary.csv', index=False)
print('\n', Pt.to_string(index=False))

fig, ax = plt.subplots(2, 1, figsize=(12, 9), dpi=110)
for s, g in solo.sort_values('close').groupby('strat'):
    ax[0].plot(g.close, g.R.cumsum(), lw=1, label=s)
ax[0].axhline(0, c='k', lw=.6); ax[0].set_title('Gold X9 presets on Dukascopy XAUUSD bid/ask, each strategy alone (cumulative R)')
ax[0].legend(ncol=9, fontsize=8); ax[0].set_ylabel('R')
for nme, c in curves.items():
    ax[1].plot(c.index, c.values, lw=1.2, label=nme)
ax[1].axhline(0, c='k', lw=.6); ax[1].set_ylabel('% of starting balance (not compounded)')
ax[1].set_title('Portfolio: MINE = 1R 1 % split (S1-S8 0.118 %, S9 0.059 %); INFL = his formula, meter 30 / divisor 6; CAP = 2.5 % open risk')
ax[1].legend(fontsize=9)
plt.tight_layout(); plt.savefig(f'{out}/equity_curves.png')
