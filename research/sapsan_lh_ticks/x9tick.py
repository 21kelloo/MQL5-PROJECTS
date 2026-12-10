"""SAPSAN Liquidity Hunter (nine Gold X9 presets) on REAL TICKS - SPEC.md. Built on research/goldx9_presets/goldx9.py:
same EA logic at the first tick of each server minute; fills / stops / targets on every tick at that tick's price."""
import os, sys, numpy as np, pandas as pd
from numba import njit
H = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, f'{H}/../goldx9_presets'); sys.path.insert(0, f'{H}/../lh_own_set')
import goldx9 as G
from goldx9 import rnd, openrisk, openpos, place, fractals, TICK, NPOS, NPEND, TFSEC
COMM, SWAP = 0.06, 0.00008
EXTRA = float(os.environ.get('X9_EXTRA_SPREAD', '0'))          # Vantage raw $6/lot RT; swap as the goldx9 research


@njit(cache=True)
def tclose(out, nt, k, s, j, tsec, ex, why, qa, qf, qr, qtm, cfg, risk, qslip):
    d = 1.0 if s == 0 else -1.0
    R1 = cfg[k, 10] / 100 * qr[k, s, j]
    nights = max(0, tsec // 86400 - qtm[k, s, j] // 86400)
    R = d * (ex - qf[k, s, j]) / R1 - (COMM + SWAP * qf[k, s, j] * nights) / R1
    out[nt, 0] = k; out[nt, 1] = d; out[nt, 2] = qtm[k, s, j]; out[nt, 3] = tsec; out[nt, 4] = qf[k, s, j]
    out[nt, 5] = qr[k, s, j]; out[nt, 6] = ex; out[nt, 7] = R; out[nt, 8] = why; out[nt, 9] = risk[k]; out[nt, 10] = qslip[k, s, j]
    qa[k, s, j] = False
    return nt + 1


@njit(cache=True)
def broker_tick(tsec, b, a, NS, pa, pe, ps, pt, qa, qf, qr, qs, qt, qtm, qx, qmv, qsv, qslip, out, nt, cfg, risk, skipped):
    """broker side on one tick: pending fills at this tick's price, then stops/targets at this tick's price."""
    for k in range(NS):
        for s in range(2):
            for j in range(NPEND):
                if not pa[k, s, j]: continue
                if (s == 0 and a >= pe[k, s, j]) or (s == 1 and b <= pe[k, s, j]):
                    px = a if s == 0 else b
                    slot = -1
                    for jj in range(NPOS):
                        if not qa[k, s, jj]: slot = jj; break
                    if openpos(k, s, px, pe[k, s, j], ps[k, s, j], pt[k, s, j], tsec, qa, qf, qr, qs, qt, qtm, qx, qmv, qsv):
                        qslip[k, s, slot] = (px - pe[k, s, j]) / TICK if s == 0 else (pe[k, s, j] - px) / TICK
                    else:
                        skipped[0] += 1
                    pa[k, s, j] = False
            for j in range(NPOS):
                if not qa[k, s, j]: continue
                if s == 0:
                    if b <= qs[k, s, j]: nt = tclose(out, nt, k, s, j, tsec, b, 3 if qmv[k, s, j] else 2, qa, qf, qr, qtm, cfg, risk, qslip)
                    elif b >= qt[k, s, j]: nt = tclose(out, nt, k, s, j, tsec, b, 4 if qsv[k, s, j] else 1, qa, qf, qr, qtm, cfg, risk, qslip)
                else:
                    if a >= qs[k, s, j]: nt = tclose(out, nt, k, s, j, tsec, a, 3 if qmv[k, s, j] else 2, qa, qf, qr, qtm, cfg, risk, qslip)
                    elif a <= qt[k, s, j]: nt = tclose(out, nt, k, s, j, tsec, a, 4 if qsv[k, s, j] else 1, qa, qf, qr, qtm, cfg, risk, qslip)
    return nt


@njit(cache=True)
def sim_month(TT, TB, TA, MS, ME, MT, MBH, MBL, tfk, TFH, TFL, FH, FL, tfi, cfg, risk, cap,
              pa, pe, ps, pt, pset, qa, qf, qr, qs, qt, qtm, qx, qmv, qsv, qslip, lastExit, lastResc, formH, formL, curTF, out, ntv, skipped):
    NS = cfg.shape[0]; half = 0.005; nt = ntv[0]
    for i in range(len(MS)):
        t = MT[i]; i0 = MS[i]; i1 = ME[i]; bo = TB[i0]; ao = TA[i0]
        for f in range(3):
            c = tfk[f, i]
            if c != curTF[f]:
                curTF[f] = c; formH[f] = bo; formL[f] = bo
            else:
                formH[f] = max(formH[f], bo); formL[f] = min(formL[f], bo)
        # (a) broker events on the first tick
        nt = broker_tick(TT[i0] // 1000, bo, ao, NS, pa, pe, ps, pt, qa, qf, qr, qs, qt, qtm, qx, qmv, qsv, qslip, out, nt, cfg, risk, skipped)
        # (b) EA tick - identical to goldx9.sim
        for k in range(NS):
            exs = int(cfg[k, 6] * 3600.0)
            if exs > 0:
                for s in range(2):
                    for j in range(NPEND):
                        if pa[k, s, j] and t >= pset[k, s, j] + exs: pa[k, s, j] = False
        for k in range(NS):
            key = t // int(cfg[k, 1])
            if key == lastExit[k]: continue
            lastExit[k] = key
            for s in range(2):
                for j in range(NPOS):
                    if not qa[k, s, j]: continue
                    ref = qr[k, s, j]; op = qf[k, s, j]
                    slD = cfg[k, 10] / 100 * ref; tpD = cfg[k, 11] / 100 * ref; trD = cfg[k, 12] / 100 * ref
                    trS = cfg[k, 13] / 100 * ref; trM = cfg[k, 14] / 100 * ref; svT = cfg[k, 15] / 100 * ref
                    svX = cfg[k, 16] / 100 * ref; beT = cfg[k, 17] / 100 * ref; beL = cfg[k, 18] / 100 * ref
                    sl = qs[k, s, j]; tp = qt[k, s, j]
                    if s == 0:
                        if not qx[k, s, j]:
                            qx[k, s, j] = True
                            if t - qtm[k, s, j] <= 600:
                                wsl = rnd(op - slD); wtp = rnd(op + tpD)
                                slw = sl < wsl - half; tpw = tp < wtp - half
                                if slw or tpw:
                                    nsl = wsl if slw else sl; ntp = wtp if tpw else tp
                                    if nsl < bo and ntp > bo: sl = nsl; tp = ntp
                        if bo <= sl - TICK:
                            qs[k, s, j] = sl; qt[k, s, j] = tp
                            nt = tclose(out, nt, k, s, j, t, bo, 3 if qmv[k, s, j] else 2, qa, qf, qr, qtm, cfg, risk, qslip); continue
                        if trD > 0 and bo > op + trS and sl < op + trM:
                            nsl = rnd(bo - trD)
                            if nsl > sl + half and nsl < bo: sl = nsl; qmv[k, s, j] = True
                        if svX > 0 and ao < ref - svT and ao < tp - svX:
                            ntp = rnd(ao + svX)
                            if ntp < tp - half and ntp > bo: tp = ntp; qsv[k, s, j] = True
                        if beT > 0 and bo > op + beT and sl < op + beL - half:
                            nsl = rnd(op + beL)
                            if nsl < bo: sl = nsl; qmv[k, s, j] = True
                    else:
                        if not qx[k, s, j]:
                            qx[k, s, j] = True
                            if t - qtm[k, s, j] <= 600:
                                wsl = rnd(op + slD); wtp = rnd(op - tpD)
                                slw = sl > wsl + half; tpw = tp > wtp + half
                                if slw or tpw:
                                    nsl = wsl if slw else sl; ntp = wtp if tpw else tp
                                    if nsl > ao and ntp < ao: sl = nsl; tp = ntp
                        if ao >= sl + TICK:
                            qs[k, s, j] = sl; qt[k, s, j] = tp
                            nt = tclose(out, nt, k, s, j, t, ao, 3 if qmv[k, s, j] else 2, qa, qf, qr, qtm, cfg, risk, qslip); continue
                        if trD > 0 and ao < op - trS and sl > op - trM:
                            nsl = rnd(ao + trD)
                            if nsl < sl - half and nsl > ao: sl = nsl; qmv[k, s, j] = True
                        if svX > 0 and bo > ref + svT and bo > tp + svX:
                            ntp = rnd(bo - svX)
                            if ntp > tp + half and ntp < ao: tp = ntp; qsv[k, s, j] = True
                        if beT > 0 and ao < op - beT and sl > op - beL + half:
                            nsl = rnd(op - beL)
                            if nsl > ao: sl = nsl; qmv[k, s, j] = True
                    qs[k, s, j] = sl; qt[k, s, j] = tp
        if cap < 1e8:
            orisk = openrisk(qa, qf, qr, qs, cfg, risk)
            for k in range(NS):
                for s in range(2):
                    for j in range(NPEND):
                        if not pa[k, s, j]: continue
                        r = risk[k] * abs(pe[k, s, j] - ps[k, s, j]) / (cfg[k, 10] / 100 * pe[k, s, j])
                        if orisk + r > cap + 1e-9: pa[k, s, j] = False
        days = t // 86400; dow = (days + 4) % 7; mins = (t % 86400) // 60
        if dow >= 1 and dow <= 5 and not (mins < 30 or mins >= 1410):
            for k in range(NS):
                key = t // int(cfg[k, 0])
                if key == lastResc[k]: continue
                lastResc[k] = key
                f = tfi[k]; cur = tfk[f, i]
                for _ in range(int(cfg[k, 5])):
                    for s in range(2):
                        npos = 0
                        for j in range(NPOS):
                            if qa[k, s, j]: npos += 1
                        if npos < cfg[k, 7]:
                            place(k, s, cur, bo, ao, t, TFH[f], TFL[f], FH[k], FL[k], formH[f], formL[f], cfg, risk, cap, pa, pe, ps, pt, pset, qa, qf, qr, qs)
                        else:
                            for j in range(NPEND): pa[k, s, j] = False
        # (c) the rest of the minute, tick by tick
        for x in range(i0 + 1, i1):
            nt = broker_tick(TT[x] // 1000, TB[x], TA[x], NS, pa, pe, ps, pt, qa, qf, qr, qs, qt, qtm, qx, qmv, qsv, qslip, out, nt, cfg, risk, skipped)
        for f in range(3):
            formH[f] = max(formH[f], MBH[i]); formL[f] = min(formL[f], MBL[i])
    ntv[0] = nt


def ticks(src, ym):
    """server-time ms, bid, ask (float)"""
    import lh_tick as L
    if src == 'vantage':
        z = np.load(f'D:/duka_cache/vantage_ticks/XAUUSD+_{ym.replace("-", "")}.npz')
        return z['t'].astype(np.int64), z['b'] / 100.0, z['a'] / 100.0 + EXTRA * 0.01      # EXTRA = added spread, points (stress)
    t, b, a = L.month_ticks(ym)
    if not len(t): return t, b, a
    import vol as V
    srv = V.srv_time(t // 60000); off = (srv.values.astype('datetime64[m]').astype(np.int64) - t // 60000) * 60000
    return t + off, b / 1000.0, a / 1000.0


MONTHS = [f'2026-{m:02d}' for m in range(1, 13)]


def minute_bars(src):
    p = f'D:/duka_cache/x9_minutes_{src}.pkl'
    if os.path.exists(p): return pd.read_pickle(p)
    out = []
    for ym in [f'2026-{m:02d}' for m in range(1, 13)]:
        t, b, a = ticks(src, ym)
        if not len(t): continue
        m = t // 60000; s = np.r_[0, np.flatnonzero(np.diff(m)) + 1]
        out.append(pd.DataFrame({'m': m[s], 'h': np.maximum.reduceat(b, s), 'l': np.minimum.reduceat(b, s)}))
    d = pd.concat(out, ignore_index=True); d.to_pickle(p); return d


def history():
    """warm-up bid minute bars before 2026 from Dukascopy M1, server time (NY+7)"""
    import vol as V
    d = pd.read_pickle('D:/duka_cache/XAUUSD_M1.pkl'); d = d[(d.index >= '2024-11-01') & (d.index < '2026-01-03')]
    srv = V.srv_time(d.index.values.astype('datetime64[m]').astype(np.int64))
    return pd.DataFrame({'m': srv.values.astype('datetime64[m]').astype(np.int64), 'h': d.bid_high.values, 'l': d.bid_low.values})


def run(src='vantage', mode='SOLO'):
    P = pd.read_csv(f'{H}/../goldx9_presets/results/presets_used.csv', index_col=0)
    mb = minute_bars(src); first = mb.m.iloc[0]
    hist = history(); allm = pd.concat([hist[hist.m < first], mb], ignore_index=True)
    idx = pd.to_datetime(allm.m.values * 60, unit='s'); fr = pd.DataFrame({'high': allm.h.values, 'low': allm.l.values}, index=idx)
    tfs = ['PERIOD_D1', 'PERIOD_H4', 'PERIOD_H1']; nb = []; HH = []; LL = []; ST = []
    for tf in tfs:
        r = fr.resample(f'{TFSEC[tf]}s', label='left', closed='left').agg({'high': 'max', 'low': 'min'}).dropna()
        ST.append(r.index.values.astype('datetime64[s]').astype(np.int64)); HH.append(r.high.values); LL.append(r.low.values); nb.append(len(r))
    mx = max(nb); TFH = np.zeros((3, mx)); TFL = np.zeros((3, mx))
    for f in range(3): TFH[f, :nb[f]] = HH[f]; TFL[f, :nb[f]] = LL[f]
    tfi = np.array([tfs.index(x) for x in P.TF], np.int64)
    FH = np.zeros((9, mx), np.bool_); FL = np.zeros((9, mx), np.bool_)
    for k in range(9):
        f = tfi[k]; a, b = fractals(TFH[f, :nb[f]], TFL[f, :nb[f]], int(P.Right.iloc[k]), int(P.Left.iloc[k])); FH[k, :nb[f]] = a; FL[k, :nb[f]] = b
    cfg = np.array([[TFSEC[p.Rescan], TFSEC[p.ExitTF], p.Right, p.Left, p.Search, p.MaxPend, p.ExpiryH, p.MaxPos, p.BuyOff, p.SellOff, p.SL, p.TP,
                     p.TrailDist, p.TrailStart, p.TrailMax, p.SalvTrig, p.SalvExit, p.BETrig, p.BELock] for _, p in P.iterrows()], np.float64)
    w = P.MyWeight.values
    if mode == 'SOLO': risk, cap = w / w.sum() * 1.0, 1e9
    else: risk, cap = w / w.sum() * 2.5, 6.25          # SAPSAN default: 2.5 x 1 % split by weight, cap 2.5 x 2.5 %
    risk = np.asarray(risk, np.float64)
    NS = 9
    def Z(dt=np.float64, sh=(NS, 2, NPEND)): return np.zeros(sh, dt)
    pa, pe, ps, pt, pset = Z(np.bool_), Z(), Z(), Z(), Z(np.int64)
    S = (NS, 2, NPOS)
    qa, qf, qr, qs, qt, qtm = Z(np.bool_, S), Z(sh=S), Z(sh=S), Z(sh=S), Z(sh=S), Z(np.int64, S)
    qx, qmv, qsv, qslip = Z(np.bool_, S), Z(np.bool_, S), Z(np.bool_, S), Z(sh=S)
    lastExit = np.full(NS, -1, np.int64); lastResc = np.full(NS, -1, np.int64); formH = np.zeros(3); formL = np.zeros(3); curTF = np.full(3, -1, np.int64)
    out = np.zeros((300000, 11)); ntv = np.zeros(1, np.int64); skipped = np.zeros(1, np.int64)
    for ym in MONTHS:
        t, b, a = ticks(src, ym)
        if not len(t): continue
        m = t // 60000; MS = np.r_[0, np.flatnonzero(np.diff(m)) + 1].astype(np.int64); ME = np.r_[MS[1:], len(t)].astype(np.int64)
        MT = (m[MS] * 60).astype(np.int64)
        MBH = np.maximum.reduceat(b, MS); MBL = np.minimum.reduceat(b, MS)
        tfk = np.zeros((3, len(MS)), np.int64)
        for f, tf in enumerate(tfs):
            sec = TFSEC[tf]; tfk[f] = np.searchsorted(ST[f], (MT // sec) * sec)
        sim_month(t, b, a, MS, ME, MT, MBH, MBL, tfk, TFH, TFL, FH, FL, tfi, cfg, risk, float(cap),
                  pa, pe, ps, pt, pset, qa, qf, qr, qs, qt, qtm, qx, qmv, qsv, qslip, lastExit, lastResc, formH, formL, curTF, out, ntv, skipped)
        print(src, mode, ym, 'trades so far', ntv[0], flush=True)
    x = pd.DataFrame(out[:ntv[0]], columns=['k', 'dir', 'open', 'close', 'fill', 'ref', 'exit', 'R', 'why', 'risk', 'slip_pts'])
    x['strat'] = 'S' + (x.k.astype(int) + 1).astype(str)
    x['open'] = pd.to_datetime(x.open.astype(np.int64), unit='s'); x['close'] = pd.to_datetime(x.close.astype(np.int64), unit='s')
    x['why'] = x.why.astype(int).map(G.WHY); x['pct'] = x.R * x.risk
    return x.sort_values('close').reset_index(drop=True), int(skipped[0])


if __name__ == '__main__':
    src, mode = sys.argv[1], sys.argv[2]
    x, sk = run(src, mode); x.to_csv(f'{H}/results/trades_{src}_{mode}' + (f'_spread+{int(EXTRA)}' if EXTRA else '') + '.csv.gz', index=False)
    print('DONE', src, mode, 'trades', len(x), 'skipped fills', sk)
