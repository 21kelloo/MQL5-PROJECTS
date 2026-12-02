"""The Protocol overnight-bias ORB on MNQ - exactly SPEC.md."""
import os, sys, numpy as np, pandas as pd
H = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, f'{H}/../sapsan_futures')
from sf import *
OUT = f'{H}/results'; os.makedirs(OUT, exist_ok=True)
N = load_mnq(); B = bars(N, 15); adx = mt5_adx(B); satr = session_atr_table(N)
pc = np.r_[np.nan, B.c.values[:-1]]
tr = np.nanmax(np.vstack([B.h.values - B.l.values, np.abs(B.h.values - pc), np.abs(B.l.values - pc)]), axis=0)
atr15 = pd.Series(tr).rolling(14).mean().values
t15 = B.t.values

def run(stopmode):
    out = []; nodays = dict(no_bias=0, no_break=0, adx_fail=0)
    for S in [d for d in np.unique(N.srv_day) if pd.Timestamp(d).dayofweek < 5]:
        o0, op = N.first_at_or_after(srv_ns(S, 420)), N.first_at_or_after(srv_ns(S, 990))   # 00:00 and 09:30 NY
        if op - o0 < 60 or op >= N.n or N.srv_day[op] != S: continue
        hi, lo = N.bh[o0:op].max(), N.bl[o0:op].min(); mid = (hi + lo) / 2; px = N.bo[op]
        if px == mid: nodays['no_bias'] += 1; continue
        bias = 1 if px > mid else -1
        k0 = np.searchsorted(t15, srv_ns(S, 990))
        if k0 >= len(t15) or t15[k0] != srv_ns(S, 990): continue
        orH, orL = B.h.values[k0], B.l.values[k0]
        iend = N.first_at_or_after(srv_ns(S, 1379)); k = k0 + 1; sig = None
        while k < len(t15) and t15[k] + 900 * 10 ** 9 <= srv_ns(S, 1365):              # candles closing by 15:45 NY
            c = B.c.values[k]
            if (bias == 1 and c > orH) or (bias == -1 and c < orL): sig = k; break
            k += 1
        if sig is None: nodays['no_break'] += 1; continue
        if not adx[sig] > 25.0: nodays['adx_fail'] += 1; continue
        i = B.i1.values[sig]                                                               # next minute after the candle
        if i >= iend or N.srv_day[i] != S: continue
        if stopmode == 'S1': dist = atr15[sig]
        else:
            ct = pd.Timestamp(N.ct_day[i]).to_datetime64(); dist = 0.30 * satr.get(ct, np.nan)
        if not np.isfinite(dist) or dist <= 0: continue
        e = entry_market(N, i, bias); sl = e - bias * dist; tp = e + bias * 1.5 * dist
        xi, xp, why, _ = walk(N, i, bias, e, sl, tp, iend)
        out.append(rec('PROTOCOL', N, bias, i, e, sl, xi, xp, why))
    t = pd.DataFrame(out); t['R'] = (t.pnl_pts * 2.0 - COMM) / (t.risk_pts * 2.0)
    return t, nodays

def st(r):
    w, l = r[r > 0].sum(), -r[r < 0].sum(); e = r.cumsum()
    return dict(n=len(r), win=round(100 * (r > 0).mean(), 1), pf=round(w / l, 3), netR=round(r.sum(), 1),
                avgR=round(r.mean(), 3), maxddR=round((e.cummax().clip(lower=0) - e).max(), 1))
rows = []
for sm in ('S1', 'S2'):
    t, nd = run(sm); t.to_csv(f'{OUT}/trades_{sm}.csv', index=False)
    print(sm, nd, 'why', t.why.value_counts().to_dict(), 'median stop pts', round(t.risk_pts.median(), 1))
    print(t.groupby(t.day.dt.year).agg(n=('R', 'size'), netR=('R', 'sum'), win=('R', lambda r: round(100 * (r > 0).mean()))).round(1).T.to_string())
    for per, a, b in (('ALL', '2019-01-01', '2026-12-31'), ('H1 2019-22', '2019-01-01', '2022-12-31'), ('H2 2023-26', '2023-01-01', '2026-12-31')):
        s = t[(t.day >= a) & (t.day <= b)]; rows.append(dict(stop=sm, period=per, **st(s.R)))
S = pd.DataFrame(rows); S.to_csv(f'{OUT}/summary.csv', index=False); print(S.to_string(index=False))
