"""Pass rate of a 2-step challenge (BrightFunded Classic: +10 %, then +5 %, daily loss 5 % of size below the previous
day's end balance, static max loss 10 %, 5 trading days per phase) started every Monday, Oct 2013 .. Oct 2025 (so every
start has at least a year of data), and funded survival over 12 months. Existing trades only, closed trades only.
Usage: python3 passrate.py REPO_ROOT OUTDIR"""
import sys, glob, numpy as np, pandas as pd
root, out = sys.argv[1], sys.argv[2]
W = {'RJ': 1, 'RG': 0.5, 'AC': 0.5, 'DC': 1, 'GS': 0.5, 'SD': 0, 'IB_NAS': 1.5, 'IB_US500': 1.5, 'NO': 1, 'VB': 1, 'RB': 1, 'NM': 0.5}
s = pd.concat([pd.read_csv(f, parse_dates=['open', 'close']) for f in glob.glob(f'{root}/research/sapsan_bidask/results_2013/trades_m1l_*.csv')])
s = s[s.strat.isin(W)]; s['wR'] = s.R * s.strat.map(W)
lh = pd.read_csv(f'{root}/research/goldx9_presets/results/trades_MINE+CAP.csv.gz', parse_dates=['open', 'close'])
days = pd.bdate_range('2013-10-01', '2026-10-30')
f = lambda x, c: x[x.close >= '2013-10-01'].groupby(x.close.dt.normalize())[c].sum().reindex(days, fill_value=0.0)
dS, dL = f(s, 'wR'), f(lh, 'pct')
act = (s.groupby(s.close.dt.normalize()).size().reindex(days, fill_value=0) + lh.groupby(lh.close.dt.normalize()).size().reindex(days, fill_value=0)) > 0


def challenge(R, a, i0, risk):
    bal, ph, td = 100.0, 1, 0
    for i in range(i0, len(R)):
        p = R[i] * risk; bal += p; td += a[i]
        if p <= -5 or bal <= 90: return 'fail', i - i0
        if bal >= (110 if ph == 1 else 105) and td >= 5:
            if ph == 2: return 'pass', i - i0
            ph, bal, td = 2, 100.0, 0
    return 'open', None


def funded(R, i0, risk, n=252):
    bal = 100.0
    for i in range(i0, min(len(R), i0 + n)):
        p = R[i] * risk; bal += p
        if p <= -5 or bal <= 90: return False
        if (i - i0) % 10 == 9 and bal > 100: bal = 100.0           # paid out every 2 weeks
    return True


starts = [i for i, t in enumerate(days) if t.dayofweek == 0 and t <= pd.Timestamp('2025-10-30')]
rows = []
for name, R in (('SAPSAN alone', dS), ('+ LH 1X', dS + dL), ('+ LH 1.5X', dS + 1.5 * dL), ('+ LH 2X', dS + 2 * dL)):
    Rv, av = R.values, act.values
    for risk in (0.5, 0.75, 1.0):
        res = [challenge(Rv, av, i, risk) for i in starts]
        st = np.array([r[0] for r in res]); dd = np.array([r[1] for r in res if r[0] == 'pass'])
        rows.append(dict(plan=name, phase='challenge', risk=risk, starts=len(st), pass_pct=round((st == 'pass').mean() * 100, 1),
                         fail_pct=round((st == 'fail').mean() * 100, 1), median_days_to_pass=int(np.median(dd)) if len(dd) else None))
    for risk in (0.25, 0.5):
        ok = np.mean([funded(Rv, i, risk) for i in starts]) * 100
        rows.append(dict(plan=name, phase='funded 12 months', risk=risk, starts=len(starts), pass_pct=round(ok, 1),
                         fail_pct=round(100 - ok, 1), median_days_to_pass=None))
T = pd.DataFrame(rows); T.to_csv(f'{out}/passrate.csv', index=False); pd.set_option('display.width', 200); print(T.to_string(index=False))
