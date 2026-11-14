"""The four Nasdaq/US-index strategies of Nas_gold v4.30 (= SAPSAN 1.20, same code and inputs): VaultBreak, NightORB,
IBS (US500 + US100), NasMom. Gold strategies excluded. Existing Dukascopy bid/ask trades (research/sapsan_bidask/
results_2013), Oct 2013 .. Oct 2026, SAPSAN weights.   Usage: python3 nas_only.py REPO_ROOT OUTDIR"""
import sys, glob, numpy as np, pandas as pd
import matplotlib; matplotlib.use('Agg'); import matplotlib.pyplot as plt
root, out = sys.argv[1], sys.argv[2]
W = {'VB': 1, 'NO': 1, 'IB_NAS': 1.5, 'IB_US500': 1.5, 'NM': 0.5}
A, B = '2013-10-01', '2026-10-30'
days = pd.bdate_range(A, B)
s = pd.concat([pd.read_csv(f, parse_dates=['open', 'close']) for f in glob.glob(f'{root}/research/sapsan_bidask/results_2013/trades_m1l_*.csv')], ignore_index=True)
s = s[(s.close >= A) & (s.close < '2026-10-31')]


def tstats(x):
    r = x.R.values; e = np.cumsum(r); yrs = (pd.Timestamp(B) - pd.Timestamp(A)).days / 365.25 if len(r) else 1
    return dict(trades=len(r), win=round((r > 0).mean() * 100, 1), PF=round(r[r > 0].sum() / -r[r <= 0].sum(), 2),
                netR=round(r.sum(), 1), maxDD_R=round(float((np.maximum.accumulate(np.r_[0, e])[1:] - e).max()), 1))


rows = []
for k in W:
    for per, a, b in (('2013-10..2019', A, '2020-01-01'), ('2020..2026-10', '2020-01-01', '2026-10-31')):
        x = s[(s.strat == k) & (s.close >= a) & (s.close < b)]
        yrs = (min(pd.Timestamp(b), pd.Timestamp(B)) - pd.Timestamp(a)).days / 365.25
        st = tstats(x); st['R_yr'] = round(st['netR'] / yrs, 1); rows.append(dict(strat=k, period=per, **st))
T = pd.DataFrame(rows); T.to_csv(f'{out}/nas_strategies.csv', index=False); pd.set_option('display.width', 200); print(T.to_string(index=False))

d = lambda q: q.groupby(q.close.dt.normalize()).wR.sum().reindex(days, fill_value=0.0)
s['wR'] = s.R * s.strat.map(W).fillna(0)
GW = {'RJ': 1, 'RG': 0.5, 'AC': 0.5, 'DC': 1, 'GS': 0.5, 'RB': 1}
s['gR'] = s.R * s.strat.map(GW).fillna(0)
dN = d(s[s.strat.isin(W)]); dO = s[s.strat.isin(GW)].groupby(s.close.dt.normalize()).gR.sum().reindex(days, fill_value=0.0)


def pst(x):
    e = x.cumsum(); yrs = (x.index[-1] - x.index[0]).days / 365.25; dd = float((e.cummax() - e).max()); m = x.resample('ME').sum()
    return dict(R_yr=round(x.sum() / yrs, 1), maxDD_R=round(dd, 1), sharpe=round(x.mean() / x.std() * np.sqrt(252), 2),
                worst_day=round(x.min(), 1), worst_month=round(m.min(), 1), pos_years=f"{(x.groupby(x.index.year).sum() > 0).sum()}/{x.index.year.nunique()}")
P = []
for per, a, b in (('2013-10..2026-10', A, B), ('2013-10..2019', A, '2019-12-31'), ('2020..2026-10', '2020-01-01', B)):
    for nm, x in (('NAS group (VB+NO+IBSx2+NM)', dN), ('Rest of SAPSAN (gold, USDJPY, DAX; no SD)', dO), ('Both', dN + dO)):
        P.append(dict(period=per, series=nm, **pst(x[a:b])))
P = pd.DataFrame(P); P.to_csv(f'{out}/nas_group.csv', index=False); print('\n', P.to_string(index=False))
print('\ncorrelation NAS group vs rest: daily %.2f, monthly %.2f' % (dN.corr(dO), dN.resample('ME').sum().corr(dO.resample('ME').sum())))
yr = pd.DataFrame({'NAS group': dN.groupby(dN.index.year).sum(), 'Rest': dO.groupby(dO.index.year).sum()}).round(1); print('\n', yr.T.to_string())
fig, ax = plt.subplots(figsize=(13, 6.5), dpi=120)
for k in W:
    x = d(s[s.strat == k].assign(wR=lambda q: q.R * W[k])); ax.plot(x.index, x.cumsum(), lw=1, label=f'{k} (weight {W[k]})')
ax.plot(dN.index, dN.cumsum(), c='k', lw=2.2, label='NAS group together')
ax.axhline(0, c='k', lw=.5); ax.grid(alpha=.25); ax.legend(fontsize=9); ax.set_ylabel('cumulative R (closed trades)')
ax.set_title('Nas_gold v4.30 / SAPSAN index strategies on Dukascopy bid/ask, Oct 2013 - Oct 2026 (gold strategies excluded)', fontsize=10)
plt.tight_layout(); plt.savefig(f'{out}/nas_group_equity.png')
