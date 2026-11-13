"""SAPSAN + CE50 (weight 0.5) + Liquidity Hunter 2X, from existing trades only (no new backtest).
SAPSAN: results_2013 trades, BrightFunded weights. CE50: research/nq_ce50/results/trades.csv.gz, MAIN variant
(both directions, M15 swing trail, 16:00 NY exit), weight 0.5, closed the same day. LH: MINE+CAP trades, 2X = its
nine strategies risk 2 R together (cap 5 R). Metrics in R; curves in % with 0.5 % per R. Pass rate and monthly
challenges as in ../passrate and ../prop_monthly.   Usage: python3 with_ce50.py REPO_ROOT OUTDIR"""
import sys, glob, numpy as np, pandas as pd
import matplotlib; matplotlib.use('Agg'); import matplotlib.pyplot as plt
root, out = sys.argv[1], sys.argv[2]
import ast, types


def funcs(path, names, glb):
    """Load these functions from an existing script without running its top-level code (same logic, same file)."""
    src = open(path).read(); mod = types.SimpleNamespace(); ns = dict(glb)
    for node in ast.parse(src).body:
        if isinstance(node, ast.FunctionDef) and node.name in names:
            exec(compile(ast.Module([node], []), path, 'exec'), ns); setattr(mod, node.name, ns[node.name])
    return mod


PR = funcs(f'{root}/research/goldx9_presets/passrate/passrate.py', {'challenge', 'funded'}, {'np': np, 'pd': pd})
PM = funcs(f'{root}/research/goldx9_presets/prop_monthly/prop_monthly.py', {'account', 'run'},
           {'np': np, 'pd': pd, 'FEE': 95.0, 'SIZE': 10000.0, 'SPLIT': 0.80})
W = {'RJ': 1, 'RG': 0.5, 'AC': 0.5, 'DC': 1, 'GS': 0.5, 'SD': 0, 'IB_NAS': 1.5, 'IB_US500': 1.5, 'NO': 1, 'VB': 1, 'RB': 1, 'NM': 0.5}
A, B = '2013-10-01', '2026-10-30'
days = pd.bdate_range(A, B)
s = pd.concat([pd.read_csv(f, parse_dates=['open', 'close']) for f in glob.glob(f'{root}/research/sapsan_bidask/results_2013/trades_m1l_*.csv')])
s = s[s.strat.isin(W)]; s['wR'] = s.R * s.strat.map(W); s['d'] = s.close.dt.normalize()
c = pd.read_csv(f'{root}/research/nq_ce50/results/trades.csv.gz', parse_dates=['day']); c = c[c.variant == 'MAIN']
c['wR'] = c.R * 0.5; c['d'] = c.day
l = pd.read_csv(f'{root}/research/goldx9_presets/results/trades_MINE+CAP.csv.gz', parse_dates=['open', 'close']); l['d'] = l.close.dt.normalize()
g = lambda x, col: x[(x.d >= A) & (x.d <= B)].groupby('d')[col].sum().reindex(days, fill_value=0.0)
n = lambda x: x[(x.d >= A) & (x.d <= B)].groupby('d').size().reindex(days, fill_value=0)
dS, dC, dL = g(s, 'wR'), g(c, 'wR'), g(l, 'pct')
act = (n(s) + n(c) + n(l)) > 0
PLANS = {'SAPSAN': dS, 'SAPSAN + CE50': dS + dC, 'SAPSAN + LH 2X': dS + 2 * dL, 'SAPSAN + CE50 + LH 2X': dS + dC + 2 * dL}


def st(d):
    e = d.cumsum(); yrs = (d.index[-1] - d.index[0]).days / 365.25; dd = float((e.cummax() - e).max())
    m = d.resample('ME').sum()
    return dict(R_yr=round(d.sum() / yrs, 1), maxDD_R=round(dd, 1), ret_DD=round(d.sum() / yrs / dd, 2),
                sharpe=round(d.mean() / d.std() * np.sqrt(252), 2), worst_day_R=round(d.min(), 1),
                worst_month_R=round(m.min(), 1), pos_months=f'{(m > 0).mean() * 100:.0f}%', days_le_m5R=int((d <= -5).sum()))


rows = []
for per, a, b in (('2013-10..2026-10', A, B), ('2013-10..2019', A, '2019-12-31'), ('2020..2026-10', '2020-01-01', B)):
    for k, d in PLANS.items(): rows.append(dict(period=per, plan=k, **st(d[a:b])))
M = pd.DataFrame(rows); M.to_csv(f'{out}/metrics_R.csv', index=False)
pd.set_option('display.width', 220); print(M.to_string(index=False))
yr = pd.DataFrame({k: d.groupby(d.index.year).sum() for k, d in PLANS.items()}).round(1).T
yr.to_csv(f'{out}/R_by_year.csv'); print('\n', yr.to_string())
print('\ncorrelation (daily): CE50 vs SAPSAN %.2f, CE50 vs LH %.2f, LH vs SAPSAN+CE50 %.2f' % (dC.corr(dS), dC.corr(dL), dL.corr(dS + dC)))

# pass rate (weekly starts Oct 2013 .. Oct 2025) and funded 12-month survival
starts = [i for i, t in enumerate(days) if t.dayofweek == 0 and t <= pd.Timestamp('2025-10-30')]
pr = []
for k, d in PLANS.items():
    for risk in (0.5, 0.75):
        res = [PR.challenge(d.values, act.values, i, risk) for i in starts]
        stt = np.array([r[0] for r in res]); dd = [r[1] for r in res if r[0] == 'pass']
        pr.append(dict(plan=k, challenge_risk=risk, pass_pct=round((stt == 'pass').mean() * 100, 1), median_days=int(np.median(dd)),
                       funded_025_12m_survive=round(np.mean([PR.funded(d.values, i, 0.25) for i in starts]) * 100, 1)))
P = pd.DataFrame(pr); P.to_csv(f'{out}/passrate.csv', index=False); print('\n', P.to_string(index=False))

# 2026 monthly 10k challenges and the same plan in every year
mm = []
for k, d in PLANS.items():
    for y in range(2014, 2027):
        x, sm = PM.run(y, d, act, 0.75, 0.25); sm['plan'] = k; mm.append(sm)
        if y == 2026: x.to_csv(f'{out}/accounts_2026_{k.replace(" + ", "_").replace(" ", "")}.csv', index=False)
Y = pd.DataFrame(mm); Y.to_csv(f'{out}/monthly_challenges.csv', index=False)
print('\n2026:\n', Y[Y.year == 2026][['plan', 'payouts', 'refunds', 'fees', 'net', 'funded_alive', 'in_challenge', 'breached']].to_string(index=False))
print('\nnet by year:\n', Y.pivot_table(index='year', columns='plan', values='net').to_string())
print('\ntotal 2014-2026:\n', Y.groupby('plan')[['net', 'breached', 'breached_funded']].sum())

# curves in % (0.5 % per R)
C = {'SAPSAN (old, no CE50)': dS * .5, 'SAPSAN + CE50': (dS + dC) * .5, 'Liquidity Hunter 2X': 2 * dL * .5,
     'SAPSAN + Liquidity Hunter 2X (no CE50)': (dS + 2 * dL) * .5,
     'SAPSAN + CE50 + Liquidity Hunter 2X': (dS + dC + 2 * dL) * .5}
fig, ax = plt.subplots(figsize=(13, 7), dpi=120)
for (k, v), col, lw, ls in zip(C.items(), ['#9ca3af', '#d97706', '#16a34a', '#7c3aed', '#1f6feb'], [1.2, 1.5, 1.5, 1.6, 2.3],
                              ['-', '-', '-', '--', '-']):
    r = st(v / .5)
    ax.plot(v.index, v.cumsum(), c=col, lw=lw, ls=ls, label=f'{k}:  {r["R_yr"] * .5:.1f} %/yr, max DD {r["maxDD_R"] * .5:.1f} %, Sharpe {r["sharpe"]}')
ax.axhline(0, c='k', lw=.6); ax.grid(alpha=.25); ax.legend(loc='upper left', fontsize=10)
ax.set_ylabel('% of starting balance, not compounded (closed trades)')
ax.set_title('Oct 2013 - Oct 2026, Dukascopy bid/ask, 0.5 % per R. SAPSAN = BrightFunded weights; CE50 weight 0.5; '
             'LH 2X = nine strategies risk 2R together, 5R cap', fontsize=9.5)
plt.tight_layout(); plt.savefig(f'{out}/equity_with_ce50.png')
