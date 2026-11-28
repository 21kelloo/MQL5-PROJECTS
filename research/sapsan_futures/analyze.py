"""Statistics and equity curves (SPEC.md: R view and $50k / $250 base-risk micro-contract view)."""
import os, numpy as np, pandas as pd
import matplotlib; matplotlib.use('Agg'); import matplotlib.pyplot as plt
H = os.path.dirname(os.path.abspath(__file__)); OUT = f'{H}/results'
COMM, BASE, ACCT = 2.0, 250.0, 50000.0
MULT = {'VB': 1.0, 'NO': 1.0, 'RN': 1.0, 'NM': 1.0, 'RG': 0.5, 'RG1pct': 0.5, 'CE50': 0.5}
PPT = {'RG': 10.0, 'RG1pct': 10.0}
NAMES = {'VB': 'Vault Break', 'NO': 'Night ORB', 'RN': 'RangeNAS', 'NM': 'NasMom (flat 15:55 CT)', 'CE50': 'CE50',
         'RG': 'Gold range', 'RG1pct': 'Gold range, 1% stop'}
COMMON = ('2019-05-06', '2026-10-30')

d = pd.read_csv(f'{OUT}/trades_all.csv', parse_dates=['day', 'etime', 'xtime'])
d['ppt'] = d.strategy.map(PPT).fillna(2.0)
d['R'] = (d.pnl_pts * d.ppt - COMM) / (d.risk_pts * d.ppt)
d['mult'] = d.strategy.map(MULT)
tgt = BASE * d.mult; rpc = d.risk_pts * d.ppt
n = np.floor(tgt / rpc); n = np.where(n >= 1, n, np.where(rpc <= 2 * tgt, 1, 0))
d['contracts'] = n.astype(int); d['usd'] = d.contracts * (d.pnl_pts * d.ppt - COMM)
d['Rw'] = d.R * d.mult                                     # portfolio R units (SAPSAN multipliers)
d['xday'] = d.xtime.dt.normalize()


def dd_stats(daily):
    eq = daily.cumsum(); peak = eq.cummax(); dd = peak - eq
    uw = (dd > 0).astype(int); runs = uw.groupby((uw == 0).cumsum()).cumsum()
    # longest under water in calendar days
    longest = 0; start = None
    for t, v in dd.items():
        if v > 0 and start is None: start = t
        if v == 0 and start is not None: longest = max(longest, (t - start).days); start = None
    if start is not None: longest = max(longest, (dd.index[-1] - start).days)
    return dd.max(), longest


def stats(t, col='R', usd=True):
    r = t[col]; w, l = r[r > 0].sum(), -r[r < 0].sum()
    dr = t.groupby('xday')[col].sum(); ddR, uw = dd_stats(dr)
    s = dict(trades=len(t), win_pct=round(100 * (r > 0).mean(), 1), pf=round(w / l, 2), net_R=round(r.sum(), 1),
             avg_R=round(r.mean(), 3), maxdd_R=round(ddR, 1), net_over_dd=round(r.sum() / ddR, 1) if ddR else np.nan,
             longest_underwater_days=uw)
    if usd:
        du = t.groupby('xday').usd.sum(); ddU, _ = dd_stats(du)
        bd = pd.Series(0.0, index=pd.bdate_range(du.index.min(), du.index.max())); bd.update(du)
        s.update(net_usd=round(t.usd.sum()), maxdd_usd=round(ddU), worst_day_usd=round(du.min()),
                 skipped=int((t.contracts == 0).sum()), avg_contracts=round(t.contracts[t.contracts > 0].mean(), 2),
                 sharpe=round(bd.mean() / bd.std() * np.sqrt(252), 2) if bd.std() > 0 else np.nan)
    return s


rows = []
for s_, t in d.groupby('strategy'):
    rows.append(dict(strategy=NAMES[s_], frm=t.day.min().date(), to=t.day.max().date(), **stats(t)))
full = pd.DataFrame(rows); full.to_csv(f'{OUT}/stats_full_period.csv', index=False)

c = d[(d.day >= COMMON[0]) & (d.day <= COMMON[1])]
rows = []
for s_, t in c.groupby('strategy'): rows.append(dict(strategy=NAMES[s_], **stats(t)))
for lab, ex in (('PORTFOLIO (gold range as coded)', 'RG1pct'), ('PORTFOLIO (gold range 1% stop)', 'RG')):
    p = c[c.strategy != ex]; s = stats(p, 'Rw'); rows.append(dict(strategy=lab, **s))
com = pd.DataFrame(rows); com.to_csv(f'{OUT}/stats_common_period.csv', index=False)

# per year ($, common period)
Y = c.pivot_table(index=c.day.dt.year, columns='strategy', values='usd', aggfunc='sum').round(0)
Y['PORTFOLIO'] = Y.drop(columns='RG1pct').sum(axis=1); Y['PORTFOLIO_RG1pct'] = Y.drop(columns=['RG', 'PORTFOLIO']).sum(axis=1)
Y.to_csv(f'{OUT}/usd_by_year.csv')
YR = c.pivot_table(index=c.day.dt.year, columns='strategy', values='R', aggfunc='sum').round(1); YR.to_csv(f'{OUT}/R_by_year.csv')
# correlation of daily R (common period, business days)
DR = c.pivot_table(index='xday', columns='strategy', values='R', aggfunc='sum').fillna(0)
corr = DR.drop(columns='RG1pct').corr().round(2); corr.to_csv(f'{OUT}/daily_corr.csv')
# monthly portfolio $
mp = c[c.strategy != 'RG1pct'].groupby(c.xday.dt.to_period('M')).usd.sum()
pos_months = round(100 * (mp > 0).mean(), 1)

pd.set_option('display.width', 250); pd.set_option('display.max_columns', 30)
print(full.to_string(index=False)); print(); print(com.to_string(index=False)); print(); print(Y.to_string()); print()
print(corr.to_string()); print('portfolio positive months %', pos_months, 'of', len(mp), '| worst month', round(mp.min()), '| best', round(mp.max()))

# ---------------------------------------------------------------- charts
plt.rcParams.update({'font.size': 10})
fig, ax = plt.subplots(2, 1, figsize=(13, 10), gridspec_kw={'height_ratios': [1.25, 1]})
cols = {'VB': '#1f77b4', 'NO': '#ff7f0e', 'RN': '#2ca02c', 'NM': '#d62728', 'CE50': '#9467bd', 'RG': '#c9a400', 'RG1pct': '#8c564b'}
port = c[c.strategy != 'RG1pct'].groupby('xday').usd.sum().cumsum()
port2 = c[c.strategy != 'RG'].groupby('xday').usd.sum().cumsum()
ax[0].plot(port.index, ACCT + port.values, color='black', lw=2, label=f'Portfolio, gold range as coded (net ${port.iloc[-1]:,.0f})')
ax[0].plot(port2.index, ACCT + port2.values, color='#8c564b', lw=1.3, ls='--', label=f'Portfolio with gold range 1% stop (net ${port2.iloc[-1]:,.0f})')
for s_ in ['VB', 'NO', 'RN', 'NM', 'CE50', 'RG']:
    e = c[c.strategy == s_].groupby('xday').usd.sum().cumsum()
    ax[0].plot(e.index, ACCT + e.values, color=cols[s_], lw=0.9, alpha=0.8, label=f'{NAMES[s_]} alone (${e.iloc[-1]:,.0f})')
ax[0].axhline(ACCT, color='grey', lw=0.6); ax[0].set_title('SAPSAN intraday strategies on CME micro futures — $50k account, $250 base risk, $2/contract RT, 1-tick slippage')
ax[0].set_ylabel('Account equity ($)'); ax[0].legend(fontsize=8.5, loc='upper left'); ax[0].grid(alpha=0.3)
ax[0].yaxis.set_major_formatter(matplotlib.ticker.FuncFormatter(lambda v, p: f'${v:,.0f}'))
for s_ in ['VB', 'NO', 'RN', 'NM', 'CE50', 'RG', 'RG1pct']:
    t = d[d.strategy == s_].groupby('xday').R.sum().cumsum()
    ax[1].plot(t.index, t.values, color=cols[s_], lw=1.1, ls='--' if s_ == 'RG1pct' else '-', label=NAMES[s_])
ax[1].axhline(0, color='grey', lw=0.6); ax[1].set_title('Each strategy in R (1 R per trade, after costs; gold from 2013, Nasdaq from 2019)')
ax[1].set_ylabel('Cumulative R'); ax[1].legend(fontsize=8.5, loc='upper left', ncol=2); ax[1].grid(alpha=0.3)
plt.tight_layout(); plt.savefig(f'{OUT}/equity_curves.png', dpi=130)
# drawdown chart for the portfolio
fig, ax = plt.subplots(figsize=(13, 3.2)); ddp = port - port.cummax()
ax.fill_between(ddp.index, ddp.values, 0, color='#d62728', alpha=0.5); ax.set_title('Portfolio drawdown ($, gold range as coded)')
ax.yaxis.set_major_formatter(matplotlib.ticker.FuncFormatter(lambda v, p: f'${v:,.0f}')); ax.grid(alpha=0.3)
plt.tight_layout(); plt.savefig(f'{OUT}/portfolio_drawdown.png', dpi=130)
