"""Topstep 50K Trading Combine simulation on the SAPSAN futures trades (portfolio as coded).
Rules: target $3,000 (raised to best day / 0.55 if a day > $1,650), trailing EOD max loss $2,000 locking at $50k,
min 2 trading days, no daily loss limit. 'strict': each day's losing trades counted before its winners (intraday low);
'eod': only end-of-day balances. A challenge starts on every trading day 2019-06 → 2026-06."""
import numpy as np, pandas as pd, sys
exec(open('analyze.py').read().split('def dd_stats')[0])
c = d[(d.strategy != 'RG1pct') & (d.day >= COMMON[0]) & (d.day <= COMMON[1])].copy()
def run(scale_base, fixed_one=False):
    t = c.copy()
    if fixed_one: t['n'] = 1
    else:
        tg = scale_base * t.mult; rpc = t.risk_pts * t.ppt
        n = np.floor(tg / rpc); t['n'] = np.where(n >= 1, n, np.where(rpc <= 2 * tg, 1, 0))
    t['u'] = t.n * (t.pnl_pts * t.ppt - COMM)
    g = t.groupby('xday').u; net = g.sum(); neg = t[t.u < 0].groupby('xday').u.sum().reindex(net.index).fillna(0)
    days = net.index; N, NG = net.values, neg.values
    res = {}
    for mode in ('strict', 'eod'):
        out = []
        starts = [i for i, x in enumerate(days) if pd.Timestamp('2019-06-01') <= x <= pd.Timestamp('2026-06-30')]
        for s in starts:
            bal, peak, best, k = 0.0, 0.0, 0.0, 0; r = None
            for j in range(s, len(days)):
                floor = min(peak - 2000, 0)
                low = bal + (NG[j] if mode == 'strict' else N[j])
                if low <= floor: r = ('fail', j - s + 1); break
                bal += N[j]; k += 1; best = max(best, N[j]); peak = max(peak, bal)
                if bal >= max(3000, best / 0.55) and k >= 2: r = ('pass', j - s + 1); break
            out.append(r or ('open', None))
        o = pd.DataFrame(out, columns=['res', 'days'])
        p = (o.res == 'pass').mean(); f = (o.res == 'fail').mean()
        res[mode] = dict(pass_pct=round(100 * p, 1), fail_pct=round(100 * f, 1),
                         med_days_pass=o[o.res == 'pass'].days.median(), med_days_fail=o[o.res == 'fail'].days.median(),
                         expected_tries=round(1 / p, 1) if p else np.inf,
                         tries_for_90pct=int(np.ceil(np.log(0.1) / np.log(1 - p))) if 0 < p < 1 else (1 if p == 1 else np.inf))
    return res
for lab, kw in [('$250 base risk (the curve shown)', dict(scale_base=250)), ('$150 base risk', dict(scale_base=150)),
                ('$100 base risk', dict(scale_base=100)), ('1 micro per trade (smallest possible)', dict(scale_base=0, fixed_one=True))]:
    r = run(**kw); print(lab); [print('  ', m, v) for m, v in r.items()]
