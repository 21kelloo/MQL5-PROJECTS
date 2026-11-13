"""Liquidity Hunter V4.0 (Gold X9 nine presets, MINE+CAP) next to the SAPSAN portfolio (BrightFunded weights).
No new backtest: uses research/sapsan_bidask/results_2013 trades and research/goldx9_presets/results/trades_MINE+CAP.
Units: R of the SAPSAN portfolio. Liquidity Hunter's whole nine-strategy pack = 1 R (its 1R split), so
LH R = its % at 1R = 1 %.   Usage: python3 combine.py REPO_ROOT OUTDIR

Mode 2: python3 combine.py REPO_ROOT OUTDIR INFL+CAP 0.5
  Liquidity Hunter with the influencer risk (his formula, meter 30 / divisor 6, 2.5 % cap), already in % of balance,
  next to SAPSAN at 0.5 % per R. Everything is then in % of the starting balance, not compounded."""
import sys, glob, numpy as np, pandas as pd
import matplotlib; matplotlib.use('Agg'); import matplotlib.pyplot as plt

root, out = sys.argv[1], sys.argv[2]
RUN = sys.argv[3] if len(sys.argv) > 3 else 'MINE+CAP'
SR = float(sys.argv[4]) if len(sys.argv) > 4 else 1.0           # SAPSAN % per R (1.0 = keep in R)
PCT = RUN != 'MINE+CAP'
U = '%' if PCT else 'R'
TAG = f'_infl_sapsan{SR:g}' if PCT else ''
W = {'RJ': 1, 'RG': 0.5, 'AC': 0.5, 'DC': 1, 'GS': 0.5, 'SD': 0, 'IB_NAS': 1.5, 'IB_US500': 1.5, 'NO': 1, 'VB': 1, 'RB': 1, 'NM': 0.5}
START, END = pd.Timestamp('2013-10-01'), pd.Timestamp('2026-10-31')
s = pd.concat([pd.read_csv(f, parse_dates=['open', 'close']) for f in glob.glob(f'{root}/research/sapsan_bidask/results_2013/trades_m1l_*.csv')])
s = s[s.strat.isin(W)]; s['wR'] = s.R * s.strat.map(W) * SR
s = s[(s.close >= START) & (s.close < END)]
lh = pd.read_csv(f'{root}/research/goldx9_presets/results/trades_{RUN}.csv.gz', parse_dates=['open', 'close'])
lh = lh[(lh.close >= START) & (lh.close < END)]
days = pd.bdate_range(START, END)
dS = s.groupby(s.close.dt.normalize()).wR.sum().reindex(days, fill_value=0.0)
dL = lh.groupby(lh.close.dt.normalize()).pct.sum().reindex(days, fill_value=0.0)        # 1R = 1 % -> R
byS = s.groupby([s.close.dt.normalize(), 'strat']).wR.sum().unstack(fill_value=0.0).reindex(days, fill_value=0.0)


def st(d):
    e = d.cumsum(); yrs = (d.index[-1] - d.index[0]).days / 365.25
    dd = float((np.maximum.accumulate(np.r_[0, e.values])[1:] - e.values).max())
    m = d.resample('ME').sum()
    return dict(total=round(d.sum(), 1), per_yr=round(d.sum() / yrs, 1), maxDD=round(dd, 1),
                ret_over_DD=round(d.sum() / yrs / dd, 2), sharpe_daily=round(d.mean() / d.std() * np.sqrt(252), 2),
                worst_day=round(d.min(), 1), worst_month=round(m.min(), 1), pos_months=f'{(m > 0).mean() * 100:.0f}%')


rows = []
for per, a, b in (('2013-10..2026-10', START, END), ('2013-10..2019', START, pd.Timestamp('2020-01-01')),
                  ('2020..2026-10', pd.Timestamp('2020-01-01'), END)):
    for name, d in (('SAPSAN', dS), ('Liquidity Hunter', dL), ('Combined', dS + dL)):
        rows.append(dict(period=per, series=name, **st(d[(d.index >= a) & (d.index < b)])))
R = pd.DataFrame(rows); R.to_csv(f'{out}/combined_summary{TAG}.csv', index=False)
pd.set_option('display.width', 200); print(R.to_string(index=False))

cor = {'SAPSAN total': (dL.corr(dS), dL.resample('ME').sum().corr(dS.resample('ME').sum()))}
for k in ['RG', 'AC', 'GS', 'DC', 'RJ', 'NO', 'NM', 'VB', 'RB']:
    cor[k] = (dL.corr(byS[k]), dL.resample('ME').sum().corr(byS[k].resample('ME').sum()))
gold = byS[['RG', 'AC', 'GS', 'DC']].sum(axis=1)
cor['SAPSAN gold (RG+AC+GS+DC)'] = (dL.corr(gold), dL.resample('ME').sum().corr(gold.resample('ME').sum()))
C = pd.DataFrame(cor, index=['daily', 'monthly']).T.round(2); C.to_csv(f'{out}/correlation{TAG}.csv'); print('\n', C.to_string())
# drawdown overlap: LH result during SAPSAN's worst stretch
e = dS.cumsum(); peak = e.cummax(); trough = (peak - e).idxmax(); pk = e[:trough].idxmax()
print(f'\nSAPSAN max DD {pk.date()} -> {trough.date()}: SAPSAN {dS[pk:trough].sum():.1f} {U}, LH {dL[pk:trough].sum():.1f} {U}')
yr = pd.DataFrame({'SAPSAN': dS.groupby(dS.index.year).sum(), 'LH': dL.groupby(dL.index.year).sum()}).round(1)
yr['Combined'] = yr.SAPSAN + yr.LH; yr.to_csv(f'{out}/by_year{TAG}.csv'); print('\n', yr.T.to_string())

fig, ax = plt.subplots(figsize=(13, 7), dpi=120)
for key, name, d, c, lw in (('Combined', 'Combined (SAPSAN + Liquidity Hunter)', dS + dL, '#1f6feb', 2.0),
                            ('SAPSAN', 'SAPSAN', dS, '#d97706', 1.4),
                            ('Liquidity Hunter', ('Liquidity Hunter V4.0 (influencer risk)' if PCT else 'Liquidity Hunter V4.0 (9 presets = 1 R)'), dL, '#16a34a', 1.4)):
    x = R[(R.series == key) & (R.period == '2013-10..2026-10')].iloc[0]
    ax.plot(d.index, d.cumsum(), c=c, lw=lw, label=f'{name}:  {x.per_yr} {U}/yr, max DD {x.maxDD} {U}')
ax.axhline(0, c='k', lw=.6); ax.grid(alpha=.25); ax.set_ylabel('% of starting balance, not compounded (closed trades)' if PCT else 'cumulative R (closed trades)')
ax.set_title(('Oct 2013 - Oct 2026, Dukascopy bid/ask. SAPSAN = BrightFunded weights (SD off) at %g %% per R. '
              'Liquidity Hunter = influencer risk (meter 30, divisor 6), 2.5 %% cap' % SR) if PCT else
             ('Oct 2013 - Oct 2026, Dukascopy bid/ask. SAPSAN = BrightFunded weights (SD off). '
              'Liquidity Hunter = 1R split over nine, 2.5R open-risk cap'), fontsize=10)
ax.legend(loc='upper left', fontsize=10)
plt.tight_layout(); plt.savefig(f'{out}/equity_three_curves{TAG}.png')
