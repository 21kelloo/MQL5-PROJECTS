"""LHD variants A/B/C (SPEC_variants.md). Usage: python3 lhd_var.py DUKA OUTDIR SYMBOL"""
import sys, os, itertools, numpy as np, pandas as pd
from numba import njit
duka, out, SYM = sys.argv[1], sys.argv[2], sys.argv[3]; os.makedirs(out, exist_ok=True)
f = {'US100': 'US100_M1A_bidask.pkl', 'XAUUSD': 'XAUUSD_M1L_bidask.pkl'}[SYM]; PT = 0.01
N = pd.read_pickle(f'{duka}/{f}'); N = N[~N.index.duplicated()].sort_index()
N.index = N.index.tz_localize('UTC').tz_convert('America/New_York').tz_localize(None) + pd.Timedelta(hours=7)
N = N[N.index.dayofweek < 5]
t = N.index; day = t.normalize()
D = N.groupby(day).agg(h=('high', 'max'), l=('low', 'min'), c=('close', 'last'))
pc = D.c.shift(1); trr = np.maximum(D.h - D.l, np.maximum((D.h - pc).abs(), (D.l - pc).abs()))
atr = trr.ewm(alpha=1 / 14, adjust=False).mean(); ema = D.c.ewm(span=200, adjust=False).mean()
dk = day.values; dp = np.searchsorted(D.index.values, dk); j = np.maximum(dp - 1, 0); has = dp > 0
prevH = np.where(has, D.h.values[j], np.nan); prevL = np.where(has, D.l.values[j], np.nan); prevA = np.where(has, atr.values[j], np.nan)
emaUp = np.where(has, D.c.values[j] > ema.values[j], False); emaDn = np.where(has, D.c.values[j] < ema.values[j], False)
emaOK = has & (D.index.values[j] >= D.index.values[0] + np.timedelta64(300, 'D'))     # EMA200 warm-up
newday = np.r_[True, dk[1:] != dk[:-1]]
dow = t.dayofweek.values.astype(np.int64); hr = t.hour.values.astype(np.int64); mi = t.minute.values.astype(np.int64)
fri = (dow == 4) & (hr >= 18) & (hr < 19)
bo, bh, bl, bc, ao, ah, al, ac = [np.ascontiguousarray(N[c].values, dtype=np.float64) for c in
                                  ('open', 'high', 'low', 'close', 'open_ask', 'high_ask', 'low_ask', 'close_ask')]
yr = t.year.values
ALL = np.ones(len(N), np.bool_)


@njit(cache=True)
def sim(newday, dow, fri, buyLv, sellLv, refA, refMid, okL, okS, bo, bh, bl, bc, ao, ah, al, ac, smode, sk, rr, trail, usetp, refresh):
    n = len(bo); MAXP = 64
    pa = np.zeros(2); pl = np.zeros(2); psd = np.zeros(2)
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
        if (not placed) and (refresh or not active) and (not fri[i]) and buyLv[i] == buyLv[i]:
            d = sk * refA[i] if smode == 0 else sk / 100.0 * refMid[i]
            if d > 0:
                if okL[i] and ao[i] < buyLv[i]: pa[0] = 1; pl[0] = buyLv[i]; psd[0] = d
                if okS[i] and bo[i] > sellLv[i]: pa[1] = 1; pl[1] = sellLv[i]; psd[1] = d
            placed = True
        for s in range(2):
            if pa[s] == 0: continue
            hit = (s == 0 and ah[i] >= pl[s]) or (s == 1 and bl[i] <= pl[s])
            if not hit: continue
            for k in range(MAXP):
                if not live[k]:
                    live[k] = True; oi[k] = i; sd[k] = psd[s]
                    if s == 0:
                        side[k] = 1; ent[k] = max(pl[s], ao[i]); sl[k] = pl[s] - psd[s]; tp[k] = pl[s] + rr * psd[s]
                    else:
                        side[k] = -1; ent[k] = min(pl[s], bo[i]); sl[k] = pl[s] + psd[s]; tp[k] = pl[s] - rr * psd[s]
                    best[k] = ent[k]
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
            if trail:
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


@njit(cache=True)
def scalp(ent_i, ent_side, ent_sl_dist, close_i, bo, bh, bl, bc, ao, ah, al, ac, rr):
    """each signal: enter at bar ent_i open, exit at SL/TP on M1 or at close_i open (time exit)."""
    m = len(ent_i); tR = np.empty(m); tc = np.empty(m, np.int64)
    for q in range(m):
        i0 = ent_i[q]; s = ent_side[q]; d = ent_sl_dist[q]
        e = ao[i0] if s == 1 else bo[i0]
        sl = e - s * d; tp = e + s * rr * d; x = 0.0; ci = close_i[q]
        for i in range(i0, close_i[q] + 1):
            if i == close_i[q]:
                x = bo[i] if s == 1 else ao[i]; ci = i; break
            if s == 1:
                if bl[i] <= sl: x = sl if i == i0 else min(sl, bo[i]); ci = i; break
                if bh[i] >= tp: x = tp if i == i0 else max(tp, bo[i]); ci = i; break
            else:
                if ah[i] >= sl: x = sl if i == i0 else max(sl, ao[i]); ci = i; break
                if al[i] <= tp: x = tp if i == i0 else min(tp, ao[i]); ci = i; break
        tR[q] = (x - e) * s / d; tc[q] = ci
    return tc, tR


def stt(R):
    if len(R) == 0: return 0, np.nan, 0.0, 0.0
    w, l = R[R > 0].sum(), -R[R <= 0].sum(); c = np.cumsum(R)
    return len(R), (w / l if l > 0 else np.inf), R.sum(), (np.maximum.accumulate(c) - c).max()


def row(R, tc, **kw):
    isin = yr[tc] < 2020; a, b = stt(R[isin]), stt(R[~isin])
    return dict(**kw, n_is=a[0], PF_is=round(a[1], 3), R_is=round(a[2], 1), DD_is=round(a[3], 1),
                n_oos=b[0], PF_oos=round(b[1], 3), R_oos=round(b[2], 1), DD_oos=round(b[3], 1))


mid = (prevH + prevL) / 2
stops = [(0, k) for k in (0.25, 0.5, 0.75, 1.0, 1.5)] + [(1, k) for k in (0.1, 0.2, 0.3, 0.5, 1.0)]
exits = [('tp', r, 0, 1) for r in (0.5, 1, 1.5, 2, 2.5, 3)] + [('tp+trail', r, 1, 1) for r in (0.5, 1, 1.5, 2, 2.5, 3)] + [('trail', 0, 1, 0)]
rows = []
# A: early entry
for fr in (0.05, 0.10, 0.20):
    rng = prevH - prevL; bL = prevH - fr * rng; sL = prevL + fr * rng
    for (sm, sk), (en, rr, trl, ut), rf in itertools.product(stops, exits, (False, True)):
        to, tc, R = sim(newday, dow, fri, bL, sL, prevA, mid, ALL, ALL, bo, bh, bl, bc, ao, ah, al, ac, sm, sk, float(rr), bool(trl), bool(ut), rf)
        rows.append(row(R, tc, var='A', f=fr, smode=sm, sk=sk, exit=en, rr=rr, mode='refresh' if rf else 'as_coded'))
# B: EMA200 filter on original levels
bL = prevH + 10 * PT; sL = prevL - 10 * PT; okL = emaOK & emaUp; okS = emaOK & emaDn
for (sm, sk), (en, rr, trl, ut), rf in itertools.product(stops, exits, (False, True)):
    to, tc, R = sim(newday, dow, fri, bL, sL, prevA, mid, okL, okS, bo, bh, bl, bc, ao, ah, al, ac, sm, sk, float(rr), bool(trl), bool(ut), rf)
    rows.append(row(R, tc, var='B', f=0.0, smode=sm, sk=sk, exit=en, rr=rr, mode='refresh' if rf else 'as_coded'))
G = pd.DataFrame(rows); G['score_is'] = G.R_is / G.DD_is.replace(0, np.nan)
# C: close beyond + momentum scalp
idx_pos = pd.Series(np.arange(len(N)), index=t)
crow = []
for tf in (15, 60):
    b = N.resample(f'{tf}min', label='left', closed='left').agg(open=('open', 'first'), high=('high', 'max'), low=('low', 'min'), close=('close', 'last')).dropna()
    b = b[b.index.dayofweek < 5]
    pcb = b.close.shift(1); trb = np.maximum(b.high - b.low, np.maximum((b.high - pcb).abs(), (b.low - pcb).abs()))
    atrb = trb.ewm(alpha=1 / 14, adjust=False).mean()
    bd = b.index.normalize(); jj = np.searchsorted(D.index.values, bd.values); okd = jj > 0
    pH = np.where(okd, D.h.values[np.maximum(jj - 1, 0)], np.nan); pL = np.where(okd, D.l.values[np.maximum(jj - 1, 0)], np.nan)
    nxt = b.index + pd.Timedelta(minutes=tf)
    ent_i = np.searchsorted(t.values, nxt.values)                                    # first M1 bar at/after next bar open
    close_t = bd + pd.Timedelta(hours=23, minutes=55); close_i = np.searchsorted(t.values, close_t.values)
    body = (b.close - b.open).values
    for k in (0.5, 1.0):
        for sm in ('candle', 'atr'):
            E = []
            for s, beyond in ((1, b.close.values > pH), (-1, b.close.values < pL)):
                mom = (s * body) >= k * atrb.values
                sig = pd.Series(beyond & mom & okd, index=b.index)
                first = sig[sig].groupby(bd[sig.values]).head(1)                    # first signal per day per side
                for ts in first.index:
                    q = b.index.get_loc(ts)
                    if ent_i[q] >= len(t) or ent_i[q] >= close_i[q] or t[ent_i[q]].normalize() != bd[q]: continue
                    e = ao[ent_i[q]] if s == 1 else bo[ent_i[q]]
                    d = (e - b.low.iat[q]) if (sm == 'candle' and s == 1) else (b.high.iat[q] - e) if sm == 'candle' else atrb.iat[q]
                    if not d > 0: continue
                    E.append((ent_i[q], s, d, close_i[q]))
            E.sort()
            ei = np.array([e[0] for e in E], np.int64); es = np.array([e[1] for e in E], np.float64)
            ed = np.array([e[2] for e in E]); ec = np.array([e[3] for e in E], np.int64)
            for rr in (0.5, 1.0, 1.5):
                tc, R = scalp(ei, es, ed, ec, bo, bh, bl, bc, ao, ah, al, ac, rr)
                crow.append(row(R, tc, var='C', tf=tf, k=k, stop=sm, rr=rr))
C = pd.DataFrame(crow); C['score_is'] = C.R_is / C.DD_is.replace(0, np.nan)
G.to_csv(f'{out}/var_AB_{SYM}.csv', index=False); C.to_csv(f'{out}/var_C_{SYM}.csv', index=False)
pd.set_option('display.width', 250)


def pick_grid(E, keys):
    E = E[E.n_is >= 300].sort_values('score_is', ascending=False)
    for _, r in E.iterrows():
        ks = sorted(G[G.smode == r.smode].sk.unique()); jx = ks.index(r.sk); ok = True
        for jj in (jx - 1, jx + 1):
            if 0 <= jj < len(ks):
                q = G[(G['var'] == r['var']) & (G.f == r.f) & (G.smode == r.smode) & (G.sk == ks[jj]) & (G.exit == r.exit) & (G.rr == r.rr) & (G['mode'] == r['mode'])]
                ok = ok and q.PF_is.iat[0] >= 1.0
        if ok: return r, E
    return None, E


for v in ('A', 'B'):
    r, E = pick_grid(G[G['var'] == v], None)
    print(f'\n=== {SYM} variant {v}: {len(G[G["var"] == v])} versions; IS PF>=1.10: {int((E.PF_is >= 1.10).sum())}; '
          f'top-20 IS profitable OOS: {int((E.head(20).R_oos > 0).sum())}/20, OOS PF>=1.10: {int((E.head(20).PF_oos >= 1.10).sum())}/20')
    print(E.head(5).to_string(index=False))
    print('CHOSEN:', None if r is None else r.drop('score_is').to_dict(), '->', None if r is None else ('PASS' if r.PF_oos >= 1.10 and r.R_oos > 0 else 'FAIL'))
E = C[C.n_is >= 300].sort_values('score_is', ascending=False)
print(f'\n=== {SYM} variant C: 24 versions'); print(C.sort_values('score_is', ascending=False).to_string(index=False))
r = E.iloc[0] if len(E) else None
print('CHOSEN:', None if r is None else r.drop('score_is').to_dict(), '->', None if r is None else ('PASS' if r.PF_oos >= 1.10 and r.R_oos > 0 else 'FAIL'))
