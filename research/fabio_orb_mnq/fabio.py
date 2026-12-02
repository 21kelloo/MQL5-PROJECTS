"""Fabio NY 30-min ORB on MNQ - exactly SPEC.md. Uses the engine in research/sapsan_futures/sf.py."""
import os, sys, numpy as np, pandas as pd
H = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, f'{H}/../sapsan_futures')
from sf import *
OUT = f'{H}/results'; os.makedirs(OUT, exist_ok=True)
N = load_mnq()

def run(long_only):
    out = []
    for S in [d for d in np.unique(N.srv_day) if pd.Timestamp(d).dayofweek < 5]:
        r0, r1 = N.first_at_or_after(srv_ns(S, 990)), N.first_at_or_after(srv_ns(S, 1020))   # 09:30, 10:00 NY
        if r1 - r0 < 20 or r1 >= N.n or N.srv_day[r1] != S: continue
        hi, lo = N.bh[r0:r1].max(), N.bl[r0:r1].min()
        iend = N.first_at_or_after(srv_ns(S, 1379))                                        # 15:59 NY
        sig = None
        for t in range(1020, 1365, 5):                                                       # bars closing by 15:45 NY
            a, b = N.first_at_or_after(srv_ns(S, t)), N.first_at_or_after(srv_ns(S, t + 5))
            if b <= a or N.srv_day[b - 1] != S: continue
            c = N.bc[b - 1]
            if c > hi: sig = (1, b); break
            if c < lo and not long_only: sig = (-1, b); break
        if sig is None: continue
        d, i = sig
        if i >= iend or N.srv_day[i] != S: continue
        e = entry_market(N, i, d); sl = lo if d == 1 else hi
        if (d == 1 and sl >= e) or (d == -1 and sl <= e): continue
        tp = e + d * abs(e - sl)
        xi, xp, why, _ = walk(N, i, d, e, sl, tp, iend)
        out.append(rec('FABIO', N, d, i, e, sl, xi, xp, why))
    t = pd.DataFrame(out)
    t['R'] = (t.pnl_pts * 2.0 - COMM) / (t.risk_pts * 2.0)            # B: fixed $ risk (1 R each)
    t['usd_1c'] = t.pnl_pts * 2.0 - COMM                               # A: 1 MNQ
    return t

def st(r):
    w, l = r[r > 0].sum(), -r[r < 0].sum(); e = r.cumsum()
    return dict(n=len(r), win=round(100 * (r > 0).mean(), 1), pf=round(w / l, 3), net=round(r.sum(), 1),
                avg=round(r.mean(), 3), maxdd=round((e.cummax().clip(lower=0) - e).max(), 1))

pd.set_option('display.width', 220)
rows = []
for lab, lo_ in (('both', False), ('long_only', True)):
    t = run(lo_); t.to_csv(f'{OUT}/trades_{lab}.csv', index=False)
    K = max(1, round(500 / (t.risk_pts.median() * 2.0)))
    nB = np.floor(500 / (t.risk_pts * 2.0)); t['usd_B'] = np.where(nB >= 1, nB * (t.pnl_pts * 2.0 - COMM), 0.0)
    t['usd_A'] = K * t.usd_1c
    for per, a, b in (('ALL', '2019-01-01', '2026-12-31'), ('H1 2019-22', '2019-01-01', '2022-12-31'), ('H2 2023-26', '2023-01-01', '2026-12-31')):
        s = t[(t.day >= a) & (t.day <= b)]
        rows.append(dict(dirs=lab, period=per, **{f'R_{k}': v for k, v in st(s.R).items()},
                         pf_fixedK=round(s.usd_A[s.usd_A > 0].sum() / -s.usd_A[s.usd_A < 0].sum(), 3),
                         net_fixedK=round(s.usd_A.sum()), dd_fixedK=round(st(s.usd_A)['maxdd']),
                         net_fixed500=round(s.usd_B.sum()), dd_fixed500=round(st(s.usd_B)['maxdd']), K=K, skipped=int((nB[s.index] < 1).sum())))
    print(lab, 'why:', t.why.value_counts().to_dict(), '| median stop pts', t.risk_pts.median())
    print(t.groupby(t.day.dt.year).agg(n=('R', 'size'), netR=('R', 'sum'), win=('R', lambda r: round(100 * (r > 0).mean())), med_stop=('risk_pts', 'median')).round(1).to_string())
S = pd.DataFrame(rows); S.to_csv(f'{OUT}/summary.csv', index=False); print(S.to_string(index=False))
