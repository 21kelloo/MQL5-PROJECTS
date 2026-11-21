"""LHD grid (SPEC_opt.md). Usage: python3 lhd_opt.py DUKA_DIR OUTDIR SYMBOL(US100|XAUUSD)"""
import sys, os, itertools, numpy as np, pandas as pd
from numba import njit
duka, out, SYM = sys.argv[1], sys.argv[2], sys.argv[3]; os.makedirs(out, exist_ok=True)
f = {'US100': 'US100_M1A_bidask.pkl', 'XAUUSD': 'XAUUSD_M1L_bidask.pkl'}[SYM]
PT = 0.01 if SYM == 'US100' else 0.01          # 10-point offset: USTEC 0.01, XAUUSD 2-decimal brokers 0.01
N = pd.read_pickle(f'{duka}/{f}'); N = N[~N.index.duplicated()].sort_index()
N.index = N.index.tz_localize('UTC').tz_convert('America/New_York').tz_localize(None) + pd.Timedelta(hours=7)
N = N[N.index.dayofweek < 5]
t = N.index; day = t.normalize()
D = N.groupby(day).agg(h=('high', 'max'), l=('low', 'min'), c=('close', 'last'))
pc = D.c.shift(1); tr = np.maximum(D.h - D.l, np.maximum((D.h - pc).abs(), (D.l - pc).abs()))
atr = tr.ewm(alpha=1 / 14, adjust=False).mean()                       # Wilder ATR(14) on D1
dk = day.values; dpos = np.searchsorted(D.index.values, dk)
newday = np.r_[True, dk[1:] != dk[:-1]]
refH = np.where(dpos > 0, D.h.values[np.maximum(dpos - 1, 0)], np.nan)
refL = np.where(dpos > 0, D.l.values[np.maximum(dpos - 1, 0)], np.nan)
refA = np.where(dpos > 0, atr.values[np.maximum(dpos - 1, 0)], np.nan)
dow = t.dayofweek.values.astype(np.int64); hr = t.hour.values.astype(np.int64)
fri = (dow == 4) & (hr >= 18) & (hr < 19)
A = [np.ascontiguousarray(N[c].values, dtype=np.float64) for c in ('open', 'high', 'low', 'close', 'open_ask', 'high_ask', 'low_ask', 'close_ask')]


@njit(cache=True)
def sim(newday, dow, fri, refH, refL, refA, bo, bh, bl, bc, ao, ah, al, ac, off, smode, sk, rr, trail, usetp, refresh):
    n = len(bo); MAXP = 64
    pa = np.zeros(2); pl = np.zeros(2); psd = np.zeros(2)          # pending active, level, stop distance
    side = np.zeros(MAXP); ent = np.zeros(MAXP); sl = np.zeros(MAXP); tp = np.zeros(MAXP); sd = np.zeros(MAXP)
    best = np.zeros(MAXP); oi = np.zeros(MAXP, np.int64); live = np.zeros(MAXP, np.bool_)
    to = np.empty(400000, np.int64); tc = np.empty(400000, np.int64); tR = np.empty(400000); nt = 0
    placed = True
    for i in range(n):
        if newday[i]:
            if dow[i] == 0 or refresh: pa[0] = 0; pa[1] = 0
            placed = False
        if fri[i]: pa[0] = 0; pa[1] = 0
        npos = 0
        for k in range(MAXP):
            if live[k]: npos += 1
        active = npos > 0 or pa[0] > 0 or pa[1] > 0
        if (not placed) and (refresh or not active) and (not fri[i]) and refH[i] == refH[i]:
            if smode == 0: d = sk * refA[i]
            else: d = sk / 100.0 * (refH[i] + refL[i]) / 2.0
            if d > 0:
                if ao[i] < refH[i]: pa[0] = 1; pl[0] = refH[i] + off; psd[0] = d
                if bo[i] > refL[i]: pa[1] = 1; pl[1] = refL[i] - off; psd[1] = d
            placed = True
        for s in range(2):
            if pa[s] == 0: continue
            hit = (s == 0 and ah[i] >= pl[s]) or (s == 1 and bl[i] <= pl[s])
            if not hit: continue
            for k in range(MAXP):
                if not live[k]:
                    live[k] = True; oi[k] = i; sd[k] = psd[s]
                    if s == 0:
                        side[k] = 1; ent[k] = max(pl[s], ao[i]); sl[k] = pl[s] - psd[s]; tp[k] = pl[s] + rr * psd[s]; best[k] = ent[k]
                    else:
                        side[k] = -1; ent[k] = min(pl[s], bo[i]); sl[k] = pl[s] + psd[s]; tp[k] = pl[s] - rr * psd[s]; best[k] = ent[k]
                    break
            pa[s] = 0
        for k in range(MAXP):
            if not live[k]: continue
            x = 0.0; done = False; same = oi[k] == i
            if side[k] == 1:
                if bl[i] <= sl[k]: x = sl[k] if same else min(sl[k], bo[i]); done = True
                elif usetp and bh[i] >= tp[k]: x = tp[k] if same else max(tp[k], bo[i]); done = True
            else:
                if ah[i] >= sl[k]: x = sl[k] if same else max(sl[k], ao[i]); done = True
                elif usetp and al[i] <= tp[k]: x = tp[k] if same else min(tp[k], ao[i]); done = True
            if done:
                to[nt] = oi[k]; tc[nt] = i; tR[nt] = (x - ent[k]) * side[k] / sd[k]; nt += 1; live[k] = False
                continue
            if trail:                                               # update after this bar -> effective next bar
                if side[k] == 1:
                    best[k] = max(best[k], bh[i])
                    if best[k] - ent[k] >= sd[k]: sl[k] = max(sl[k], best[k] - sd[k])
                else:
                    best[k] = min(best[k], al[i])
                    if ent[k] - best[k] >= sd[k]: sl[k] = min(sl[k], best[k] + sd[k])
    for k in range(MAXP):
        if live[k]:
            x = bc[n - 1] if side[k] == 1 else ac[n - 1]
            to[nt] = oi[k]; tc[nt] = n - 1; tR[nt] = (x - ent[k]) * side[k] / sd[k]; nt += 1
    return to[:nt], tc[:nt], tR[:nt]


yr = t.year.values
stops = [(0, k) for k in (0.25, 0.5, 0.75, 1.0, 1.5)] + [(1, k) for k in (0.1, 0.2, 0.3, 0.5, 1.0)]
exits = [('tp', r, 0, 1) for r in (0.5, 1, 1.5, 2, 2.5, 3)] + [('tp+trail', r, 1, 1) for r in (0.5, 1, 1.5, 2, 2.5, 3)] + [('trail', 0, 1, 0)]
rows = []
def st(R, e):
    w, l = R[R > 0].sum(), -R[R <= 0].sum(); c = np.cumsum(R)
    return len(R), w / l if l > 0 else np.inf, R.sum(), (np.maximum.accumulate(c) - c).max() if len(R) else 0.0
for (sm, sk), (en, rr, trl, usetp), rf in itertools.product(stops, exits, (False, True)):
    to, tc, R = sim(newday, dow, fri, refH, refL, refA, *A, 10 * PT, sm, sk, float(rr), bool(trl), bool(usetp), rf)
    isin = yr[tc] < 2020
    a = st(R[isin], 0); b = st(R[~isin], 0)
    rows.append(dict(stop=('ATRx' if sm == 0 else 'pct') + str(sk), smode=sm, sk=sk, exit=en, rr=rr, mode='refresh' if rf else 'as_coded',
                     n_is=a[0], PF_is=round(a[1], 3), R_is=round(a[2], 1), DD_is=round(a[3], 1),
                     n_oos=b[0], PF_oos=round(b[1], 3), R_oos=round(b[2], 1), DD_oos=round(b[3], 1)))
G = pd.DataFrame(rows); G['score_is'] = G.R_is / G.DD_is.replace(0, np.nan)
G.to_csv(f'{out}/grid_{SYM}.csv', index=False)
print(SYM, 'versions', len(G), 'IS start', t[0].date(), 'end', t[-1].date())
E = G[G.n_is >= 300].copy()
def nb_ok(r):
    ks = sorted(G[G.smode == r.smode].sk.unique()); j = ks.index(r.sk); ok = True
    for jj in (j - 1, j + 1):
        if 0 <= jj < len(ks):
            q = G[(G.smode == r.smode) & (G.sk == ks[jj]) & (G.exit == r.exit) & (G.rr == r.rr) & (G['mode'] == r['mode'])]
            ok = ok and q.PF_is.iat[0] >= 1.0
    return ok
E = E.sort_values('score_is', ascending=False)
pick = None
for _, r in E.iterrows():
    if nb_ok(r): pick = r; break
pd.set_option('display.width', 250)
print('top 20 in-sample:\n', E.head(20).to_string(index=False))
print('of the top 20 in-sample, profitable out-of-sample:', int((E.head(20).R_oos > 0).sum()), '/ 20; OOS PF >= 1.10:', int((E.head(20).PF_oos >= 1.10).sum()))
print('versions with IS PF >= 1.10:', int((E.PF_is >= 1.10).sum()), 'of', len(E), ' of those OOS PF >= 1.10:', int(((E.PF_is >= 1.10) & (E.PF_oos >= 1.10)).sum()))
print('\nCHOSEN (in-sample only):\n', pick.to_string() if pick is not None else None)
if pick is not None: print('PASS' if (pick.PF_oos >= 1.10 and pick.R_oos > 0) else 'FAIL')
