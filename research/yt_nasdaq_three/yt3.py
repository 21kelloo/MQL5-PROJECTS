"""Three Nasdaq strategies on MNQ - exactly SPEC.md."""
import os, sys, numpy as np, pandas as pd
H = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, f'{H}/../sapsan_futures')
from sf import *
OUT = f'{H}/results'; os.makedirs(OUT, exist_ok=True)
N = load_mnq(); TICK = 0.25

# ---------------------------------------------------------------- RTH matrices (day x minute 0..389 from 09:30 ET)
ny = N.utc.tz_convert('America/New_York')
mo = (ny.hour * 60 + ny.minute).values - 570
rth = (mo >= 0) & (mo < 390) & (ny.dayofweek.values < 5)
day = ny.normalize().tz_localize(None).values
df = pd.DataFrame({'d': day[rth], 'k': mo[rth], 'i': np.flatnonzero(rth)})
days = np.unique(df.d.values); D = len(days); di = {d: j for j, d in enumerate(days)}
IDX = np.full((D, 390), -1, dtype=np.int64); IDX[df.d.map(di).values, df.k.values] = df.i.values
def mat(arr):
    M = np.where(IDX >= 0, arr[np.clip(IDX, 0, None)], np.nan); return M
O_, Hh, Ll, Cc, V = mat(N.bo), mat(N.bh), mat(N.bl), mat(N.bc), mat(N.vol)
Cf = pd.DataFrame(Cc).ffill(axis=1).values
full = (IDX[:, 0] >= 0) & ((IDX >= 0).sum(1) >= 300)            # a usable regular session

def st(r):
    r = pd.Series(r); w, l = r[r > 0].sum(), -r[r < 0].sum(); e = r.cumsum()
    return dict(n=len(r), win=round(100 * (r > 0).mean(), 1), pf=round(w / l, 3) if l else np.nan, net=round(r.sum(), 1),
                avg=round(r.mean(), 3), maxdd=round((e.cummax().clip(lower=0) - e).max(), 1))

# ---------------------------------------------------------------- A / B: 5-minute opening candle
dH = np.nanmax(Hh, 1); dL = np.nanmin(Ll, 1); dC = Cf[:, -1]
tr = np.maximum(dH, np.r_[np.nan, dC[:-1]]) - np.minimum(dL, np.r_[np.nan, dC[:-1]]); tr[0] = dH[0] - dL[0]
_f = np.flatnonzero(full); _a = pd.Series(tr[_f]).rolling(14).mean().shift(1).values   # 14 completed full sessions before today
ATR = np.full(D, np.nan); ATR[_f] = _a                                                  # (bug fix: half-days are skipped, not NaN for 14 days)

def orb(mode):
    out = []
    for j in range(D):
        if not full[j]: continue
        ok = IDX[j, :5] >= 0
        if ok.sum() < 4: continue
        o, c = O_[j, 0], Cf[j, 4]
        if c == o: continue
        d = 1 if c > o else -1
        i = IDX[j, 5]
        if i < 0: continue
        e = entry_market(N, i, d)
        if mode == 'A':
            sl = np.nanmin(Ll[j, :5]) if d == 1 else np.nanmax(Hh[j, :5])
            if (d == 1 and sl >= e) or (d == -1 and sl <= e): continue
            tp = e + d * 10 * abs(e - sl)
        else:
            if not np.isfinite(ATR[j]): continue
            sl = e - d * 0.10 * ATR[j]; tp = None
        iend = IDX[j, 389] if IDX[j, 389] >= 0 else N.first_at_or_after(int(pd.Timestamp(days[j]).tz_localize('America/New_York').value + 959 * 60 * 10**9))
        xi, xp, why, _ = walk(N, i, d, e, sl, tp, iend)
        out.append(rec('ORB5' + mode, N, d, i, e, sl, xi, xp, why))
    t = pd.DataFrame(out); t['day'] = pd.to_datetime([pd.Timestamp(x).normalize() for x in t.etime])
    t['usd_1c'] = t.pnl_pts * 2.0 - COMM; t['R'] = t.usd_1c / (t.risk_pts * 2.0)
    return t

# ---------------------------------------------------------------- C: noise band
def noise():
    move = np.abs(Cf - O_[:, [0]])
    out = []; prevC = np.r_[np.nan, dC[:-1]]
    for j in range(D):
        if not full[j] or j < 15: continue
        hist = [x for x in range(j - 1, -1, -1) if full[x]][:14]          # last 14 full sessions (bug fix: a half-day no longer
        if len(hist) < 14: continue                                       # blocks the next 14 sessions)
        sig = move[hist].mean(0); O = O_[j, 0]; C1 = prevC[j]
        UB = max(O, C1) + sig; LB = min(O, C1) - sig
        tp = (Hh[j] + Ll[j] + Cf[j]) / 3.0; vol = np.nan_to_num(V[j]); pv = np.nancumsum(np.nan_to_num(tp) * vol); cv = np.cumsum(vol)
        vwap = np.where(cv > 0, pv / np.where(cv > 0, cv, 1), np.nan)
        pos = 0; ent = None
        def px(k, side):                                         # market fill at the open of minute k
            o = O_[j, k] if np.isfinite(O_[j, k]) else Cf[j, k - 1]
            return o + side * TICK
        for k in range(30, 390, 30):
            P, m = Cf[j, k - 1], k - 1
            if pos == 1 and P <= max(UB[m], vwap[m]): out.append((days[j], 1, ent[0], px(k, -1), ent[1], ent[2])); pos = 0
            elif pos == -1 and P >= min(LB[m], vwap[m]): out.append((days[j], -1, ent[0], px(k, 1), ent[1], ent[2])); pos = 0
            if pos == 0:
                if P > UB[m]: pos = 1; e = px(k, 1); ent = (e, k, abs(e - max(UB[m], vwap[m])))
                elif P < LB[m]: pos = -1; e = px(k, -1); ent = (e, k, abs(e - min(LB[m], vwap[m])))
        if pos != 0: out.append((days[j], pos, ent[0], px(389, -pos), ent[1], ent[2]))
    t = pd.DataFrame(out, columns=['day', 'dir', 'entry', 'exit', 'k', 'dist'])
    t['pnl_pts'] = t.dir * (t.exit - t.entry); t['usd_1c'] = t.pnl_pts * 2.0 - COMM
    U = t.dist.median() * 2.0; t['R'] = t.usd_1c / U; t['day'] = pd.to_datetime(t.day)
    return t, U

def uw(daily):
    eq = daily.cumsum(); pk = eq.cummax(); longest = 0; s0 = None; n60 = 0
    for d, v in (pk - eq).items():
        if v > 1e-9 and s0 is None: s0 = d
        if v <= 1e-9 and s0 is not None:
            L = (d - s0).days; longest = max(longest, L); n60 += L > 60; s0 = None
    op = (eq.index[-1] - s0).days if s0 is not None else 0
    return dict(longest_uw_days=max(longest, op), spells_over_60d=n60 + (op > 60), open_now_days=op)

if __name__ == '__main__':
    pd.set_option('display.width', 250)
    A, B = orb('A'), orb('B'); C, U = noise()
    print('C: 1 R =', round(U, 2), '$ (median entry-to-exit-level distance', round(U / 2, 2), 'pts)')
    rows = []
    for nm, t in (('A ORB5 paper 10R', A), ('B ORB5 10% ATR stop', B), ('C noise band', C)):
        t.to_csv(f'{OUT}/trades_{nm.split()[0]}.csv', index=False)
        for per, a, b in (('ALL', '2019-01-01', '2026-12-31'), ('H1 2019-22', '2019-01-01', '2022-12-31'), ('H2 2023-26', '2023-01-01', '2026-12-31')):
            s = t[(t.day >= a) & (t.day <= b)]
            rows.append(dict(strategy=nm, period=per, **st(s.R.values), net_usd_1c=round(s.usd_1c.sum()), **uw(s.groupby('day').R.sum())))
        print(nm, t.groupby(t.day.dt.year).R.agg(['size', 'sum']).round(1).T.to_string())
    S = pd.DataFrame(rows); S.to_csv(f'{OUT}/summary.csv', index=False); print(S.to_string(index=False))
    print('B why:', B.why.value_counts().to_dict(), '| A why:', A.why.value_counts().to_dict())
    print('median stop pts A', A.risk_pts.median(), 'B', B.risk_pts.median())
