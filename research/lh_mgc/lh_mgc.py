"""[MGC copy: rules lh_mgc/SPEC.md] Gold X9 nine presets (Liquidity Hunter V4.0) on Dukascopy XAUUSD M1 BID+ASK, 2008-2026. Rules: SPEC.md.
Usage: python3 goldx9.py PATH_TO_V4.mq5 SAPSAN_CODE_DIR OUTDIR   (data: ba_sims.load('XAUUSD', 'M1L'))"""
import os, re, sys, numpy as np, pandas as pd
from numba import njit

_G = pd.read_pickle('/home/claude/fxresearch/duka/XAUUSD_M1L_bidask.pkl').close.loc['2020':'2026-10'].median()
_C = pd.read_pickle('/home/claude/fxresearch/mgc/MGC_M1_bidask.pkl').close.loc['2020':'2026-10'].median()
TICK, DUP, FRACMIN_PCT, BUFFER_MIN = 0.10, 0.05 / _G * _C, 0.02, 30      # MGC tick; duplicate distance: same % of price as $0.05 on gold
COMM, SWAP = 0.0, 0.0                                                    # SPEC amendment 2: commission applied after the run with real prices; no swap
print('DUP on MGC', round(DUP, 3), 'COMM', COMM, flush=True)
TFSEC = {'PERIOD_M1': 60, 'PERIOD_M5': 300, 'PERIOD_M15': 900, 'PERIOD_H1': 3600, 'PERIOD_H4': 14400, 'PERIOD_D1': 86400}
FIELDS = ['TF', 'Rescan', 'ExitTF', 'Right', 'Left', 'Search', 'MaxPend', 'ExpiryH', 'MaxPos', 'BuyOff', 'SellOff', 'SL', 'TP',
          'TrailDist', 'TrailStart', 'TrailMax', 'SalvTrig', 'SalvExit', 'BETrig', 'BELock', 'XWeight', 'MyWeight']
NPOS, NPEND = 40, 10


def presets(mq5):
    src = open(mq5, encoding='utf-8').read()
    P = []
    for k in range(1, 10):
        d = {}
        for f in FIELDS:
            m = re.search(rf'input\s+\w+\s+InpS{k}_{f}\s*=\s*([^;]+);', src)
            v = m.group(1).strip()
            d[f] = v if v.startswith('PERIOD_') else float(v)
        P.append(d)
    return pd.DataFrame(P, index=[f'S{k}' for k in range(1, 10)])


def load(code):
    """Same loader as the SAPSAN long-history runs: Dukascopy UTC -> server time (New York + 7 h), bad bars dropped."""
    sys.path.insert(0, code); import ba_sims as B
    B.DUKA = os.environ.get('LHDIR', '/home/claude/fxresearch/mgc/'); d = B.load(os.environ.get('LHSYM', 'MGC'), 'M1')
    a, b = os.environ.get('FROM', '2020-01-01'), os.environ.get('TO', '2026-11-01')
    return d[(d.index >= a) & (d.index < b)]


@njit(cache=True)
def rnd(x):
    return np.floor(x / 0.10 + 0.5) * 0.10


@njit(cache=True)
def fractals(H, L, fr, fl):
    n = len(H); fh = np.zeros(n, np.bool_); fq = np.zeros(n, np.bool_)
    for c in range(fl, n - fr):
        okh = True; okl = True
        for j in range(1, fr + 1):
            if H[c + j] > H[c]: okh = False
            if L[c + j] < L[c]: okl = False
        for j in range(1, fl + 1):
            if H[c - j] > H[c]: okh = False
            if L[c - j] < L[c]: okl = False
        fh[c] = okh; fq[c] = okl
    return fh, fq


@njit(cache=True)
def sim(T, BO, BH, BL, AO, AH, AL, tfk, TFH, TFL, FH, FL, tfi, cfg, risk, cap):
    """cfg columns: 0 rescanSec 1 exitSec 2 fr 3 fl 4 search 5 maxPend 6 expiryH 7 maxPos 8 buyOff 9 sellOff 10 sl 11 tp
    12 trD 13 trS 14 trM 15 svT 16 svX 17 beT 18 beL.  Returns trade records."""
    NS = cfg.shape[0]; n = len(T); half = 0.005
    # pending: [k, side, slot] -> active, entry, sl, tp, setup
    pa = np.zeros((NS, 2, NPEND), np.bool_); pe = np.zeros((NS, 2, NPEND)); ps = np.zeros((NS, 2, NPEND))
    pt = np.zeros((NS, 2, NPEND)); pset = np.zeros((NS, 2, NPEND), np.int64)
    # positions: active, fill, ref, sl, tp, fill time, fill bar, fixed, sl moved, salvage
    qa = np.zeros((NS, 2, NPOS), np.bool_); qf = np.zeros((NS, 2, NPOS)); qr = np.zeros((NS, 2, NPOS))
    qs = np.zeros((NS, 2, NPOS)); qt = np.zeros((NS, 2, NPOS)); qtm = np.zeros((NS, 2, NPOS), np.int64)
    qx = np.zeros((NS, 2, NPOS), np.bool_); qmv = np.zeros((NS, 2, NPOS), np.bool_); qsv = np.zeros((NS, 2, NPOS), np.bool_)
    MAXT = 600000
    out = np.zeros((MAXT, 10))      # k, side(1 buy/-1 sell), open t, close t, fill, ref, exit, R, why, risk%
    nt = 0
    lastExit = np.full(NS, -1, np.int64); lastResc = np.full(NS, -1, np.int64)
    formH = np.zeros(3); formL = np.zeros(3); curTF = np.full(3, -1, np.int64)
    skipped_full = 0
    # instrumentation only (does not change any decision): open positions + pending orders at each bar open after the
    # EA tick, and server requests (order sends, deletions, modifications, EA closes) per server day
    hist = np.zeros(400, np.int64); hpos = np.zeros(400, np.int64); hpen = np.zeros(400, np.int64)
    d0 = T[0] // 86400; req = np.zeros(T[-1] // 86400 - d0 + 1, np.int64)

    for i in range(n):
        t = T[i]; bo = BO[i]; ao = AO[i]
        # forming fractal-TF bar high/low so far (MT5 bar 0 at the first tick of this M1 bar = its open)
        for f in range(3):
            c = tfk[f, i]
            if c != curTF[f]:
                curTF[f] = c; formH[f] = bo; formL[f] = bo     # later in this loop: + this bar's high/low (end of bar)
            else:
                formH[f] = max(formH[f], bo); formL[f] = min(formL[f], bo)

        # ---- (a) broker events at the open tick: pending gaps, position gaps
        for k in range(NS):
            for s in range(2):
                for j in range(NPOS):
                    if not qa[k, s, j]: continue
                    ex = 0.0; why = 0
                    if s == 0:
                        if bo <= qs[k, s, j]: ex = bo; why = 3 if qmv[k, s, j] else 2
                        elif bo >= qt[k, s, j]: ex = bo; why = 4 if qsv[k, s, j] else 1
                    else:
                        if ao >= qs[k, s, j]: ex = ao; why = 3 if qmv[k, s, j] else 2
                        elif ao <= qt[k, s, j]: ex = ao; why = 4 if qsv[k, s, j] else 1
                    if why > 0:
                        nt = close(out, nt, k, s, j, t, ex, why, qa, qf, qr, qtm, cfg, risk)
                for j in range(NPEND):
                    if not pa[k, s, j]: continue
                    if (s == 0 and ao >= pe[k, s, j]) or (s == 1 and bo <= pe[k, s, j]):
                        px = ao if s == 0 else bo
                        if not openpos(k, s, px, pe[k, s, j], ps[k, s, j], pt[k, s, j], t, qa, qf, qr, qs, qt, qtm, qx, qmv, qsv):
                            skipped_full += 1
                        pa[k, s, j] = False

        # ---- (b) EA tick: expiry, management, cap, entries
        for k in range(NS):
            exs = int(cfg[k, 6] * 3600.0)
            if exs > 0:
                for s in range(2):
                    for j in range(NPEND):
                        if pa[k, s, j] and t >= pset[k, s, j] + exs: pa[k, s, j] = False; req[t // 86400 - d0] += 1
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
                                    if nsl < bo and ntp > bo: sl = nsl; tp = ntp; req[t // 86400 - d0] += 1
                        if bo <= sl - TICK:
                            qs[k, s, j] = sl; qt[k, s, j] = tp
                            nt = close(out, nt, k, s, j, t, bo, 3 if qmv[k, s, j] else 2, qa, qf, qr, qtm, cfg, risk); req[t // 86400 - d0] += 1; continue
                        if trD > 0 and bo > op + trS and sl < op + trM:
                            nsl = rnd(bo - trD)
                            if nsl > sl + half and nsl < bo: sl = nsl; qmv[k, s, j] = True; req[t // 86400 - d0] += 1
                        if svX > 0 and ao < ref - svT and ao < tp - svX:
                            ntp = rnd(ao + svX)
                            if ntp < tp - half and ntp > bo: tp = ntp; qsv[k, s, j] = True; req[t // 86400 - d0] += 1
                        if beT > 0 and bo > op + beT and sl < op + beL - half:
                            nsl = rnd(op + beL)
                            if nsl < bo: sl = nsl; qmv[k, s, j] = True; req[t // 86400 - d0] += 1
                    else:
                        if not qx[k, s, j]:
                            qx[k, s, j] = True
                            if t - qtm[k, s, j] <= 600:
                                wsl = rnd(op + slD); wtp = rnd(op - tpD)
                                slw = sl > wsl + half; tpw = tp > wtp + half
                                if slw or tpw:
                                    nsl = wsl if slw else sl; ntp = wtp if tpw else tp
                                    if nsl > ao and ntp < ao: sl = nsl; tp = ntp; req[t // 86400 - d0] += 1
                        if ao >= sl + TICK:
                            qs[k, s, j] = sl; qt[k, s, j] = tp
                            nt = close(out, nt, k, s, j, t, ao, 3 if qmv[k, s, j] else 2, qa, qf, qr, qtm, cfg, risk); req[t // 86400 - d0] += 1; continue
                        if trD > 0 and ao < op - trS and sl > op - trM:
                            nsl = rnd(ao + trD)
                            if nsl < sl - half and nsl > ao: sl = nsl; qmv[k, s, j] = True; req[t // 86400 - d0] += 1
                        if svX > 0 and bo > ref + svT and bo > tp + svX:
                            ntp = rnd(bo - svX)
                            if ntp > tp + half and ntp < ao: tp = ntp; qsv[k, s, j] = True; req[t // 86400 - d0] += 1
                        if beT > 0 and ao < op - beT and sl > op - beL + half:
                            nsl = rnd(op - beL)
                            if nsl > ao: sl = nsl; qmv[k, s, j] = True; req[t // 86400 - d0] += 1
                    qs[k, s, j] = sl; qt[k, s, j] = tp

        # open-risk cap on existing pendings
        if cap < 1e8:
            orisk = openrisk(qa, qf, qr, qs, cfg, risk)
            for k in range(NS):
                for s in range(2):
                    for j in range(NPEND):
                        if not pa[k, s, j]: continue
                        r = risk[k] * abs(pe[k, s, j] - ps[k, s, j]) / (cfg[k, 10] / 100 * pe[k, s, j])
                        if orisk + r > cap + 1e-9: pa[k, s, j] = False; req[t // 86400 - d0] += 1

        # entries
        days = t // 86400; dow = (days + 4) % 7; mins = (t % 86400) // 60
        dayok = dow >= 1 and dow <= 5
        inbuf = mins < BUFFER_MIN or mins >= 1440 - BUFFER_MIN
        if dayok and not inbuf:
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
                            req[t // 86400 - d0] += place(k, s, cur, bo, ao, t, TFH[f], TFL[f], FH[k], FL[k], formH[f], formL[f], cfg, risk, cap,
                                                          pa, pe, ps, pt, pset, qa, qf, qr, qs)
                        else:
                            for j in range(NPEND):
                                if pa[k, s, j]: req[t // 86400 - d0] += 1
                                pa[k, s, j] = False

        npo = 0; npe = 0
        for k in range(NS):
            for s in range(2):
                for j in range(NPOS):
                    if qa[k, s, j]: npo += 1
                for j in range(NPEND):
                    if pa[k, s, j]: npe += 1
        hist[min(npo + npe, 399)] += 1; hpos[min(npo, 399)] += 1; hpen[min(npe, 399)] += 1

        # ---- (c) inside the bar: pendings fill, then stops/targets (stop first)
        for k in range(NS):
            for s in range(2):
                for j in range(NPEND):
                    if not pa[k, s, j]: continue
                    if (s == 0 and AH[i] >= pe[k, s, j]) or (s == 1 and BL[i] <= pe[k, s, j]):
                        if not openpos(k, s, pe[k, s, j], pe[k, s, j], ps[k, s, j], pt[k, s, j], t, qa, qf, qr, qs, qt, qtm, qx, qmv, qsv):
                            skipped_full += 1
                        pa[k, s, j] = False
                for j in range(NPOS):
                    if not qa[k, s, j]: continue
                    if s == 0:
                        if BL[i] <= qs[k, s, j]: nt = close(out, nt, k, s, j, t, qs[k, s, j], 3 if qmv[k, s, j] else 2, qa, qf, qr, qtm, cfg, risk)
                        elif BH[i] >= qt[k, s, j]: nt = close(out, nt, k, s, j, t, qt[k, s, j], 4 if qsv[k, s, j] else 1, qa, qf, qr, qtm, cfg, risk)
                    else:
                        if AH[i] >= qs[k, s, j]: nt = close(out, nt, k, s, j, t, qs[k, s, j], 3 if qmv[k, s, j] else 2, qa, qf, qr, qtm, cfg, risk)
                        elif AL[i] <= qt[k, s, j]: nt = close(out, nt, k, s, j, t, qt[k, s, j], 4 if qsv[k, s, j] else 1, qa, qf, qr, qtm, cfg, risk)
        # this M1 bar is now finished: it belongs to the forming fractal bar seen at the next tick
        for f in range(3):
            formH[f] = max(formH[f], BH[i]); formL[f] = min(formL[f], BL[i])
    return out[:nt], skipped_full, hist, hpos, hpen, req


@njit(cache=True)
def openrisk(qa, qf, qr, qs, cfg, risk):
    r = 0.0
    for k in range(qa.shape[0]):
        for s in range(2):
            for j in range(qa.shape[2]):
                if not qa[k, s, j]: continue
                d = (qf[k, s, j] - qs[k, s, j]) if s == 0 else (qs[k, s, j] - qf[k, s, j])
                if d > 0: r += risk[k] * d / (cfg[k, 10] / 100 * qr[k, s, j])
    return r


@njit(cache=True)
def openpos(k, s, px, ref, sl, tp, t, qa, qf, qr, qs, qt, qtm, qx, qmv, qsv):
    for j in range(qa.shape[2]):
        if not qa[k, s, j]:
            qa[k, s, j] = True; qf[k, s, j] = px; qr[k, s, j] = ref; qs[k, s, j] = sl; qt[k, s, j] = tp
            qtm[k, s, j] = t; qx[k, s, j] = False; qmv[k, s, j] = False; qsv[k, s, j] = False
            return True
    return False


@njit(cache=True)
def close(out, nt, k, s, j, t, ex, why, qa, qf, qr, qtm, cfg, risk):
    d = 1.0 if s == 0 else -1.0
    R1 = cfg[k, 10] / 100 * qr[k, s, j]
    nights = max(0, t // 86400 - qtm[k, s, j] // 86400)
    R = d * (ex - qf[k, s, j]) / R1 - (COMM + SWAP * qf[k, s, j] * nights) / R1
    out[nt, 0] = k; out[nt, 1] = d; out[nt, 2] = qtm[k, s, j]; out[nt, 3] = t; out[nt, 4] = qf[k, s, j]
    out[nt, 5] = qr[k, s, j]; out[nt, 6] = ex; out[nt, 7] = R; out[nt, 8] = why; out[nt, 9] = risk[k]
    qa[k, s, j] = False
    return nt + 1


@njit(cache=True)
def place(k, s, cur, bid, ask, t, H, L, fh, fq, fH, fL, cfg, risk, cap, pa, pe, ps, pt, pset, qa, qf, qr, qs):
    fr = int(cfg[k, 2]); fl = int(cfg[k, 3]); search = int(cfg[k, 4]); mp = int(cfg[k, 5])
    if cur + 1 < search + fl + 2: return 0                          # warm-up (SPEC)
    fmin = FRACMIN_PCT / 100 * bid
    off = (cfg[k, 8] if s == 0 else cfg[k, 9]) / 100 * bid
    # ---- X9FindSwing
    hs = fH; ls = fL
    for b in range(1, fr + 1):
        hs = max(hs, H[cur - b]); ls = min(ls, L[cur - b])
    sw = 0.0; entry = 0.0
    for bar in range(fr + 1, search):
        c = cur - bar
        if c - fl < 0: break
        if s == 0:
            p = H[c]
            if fh[c] and p > ask + fmin and p >= hs:
                e = rnd(rnd(p) + off)
                dup = False
                for j in range(NPEND):
                    if pa[k, s, j] and abs(pe[k, s, j] - e) < DUP: dup = True
                if not dup: sw = p; entry = e; break
            hs = max(hs, H[c])
        else:
            p = L[c]
            if fq[c] and p < bid - fmin and p <= ls:
                e = rnd(rnd(p) - off)
                dup = False
                for j in range(NPEND):
                    if pa[k, s, j] and abs(pe[k, s, j] - e) < DUP: dup = True
                if not dup: sw = p; entry = e; break
            ls = min(ls, L[c])
    if sw <= 0: return 0
    # ---- X9PlaceEntry
    half = 0.005
    cnt = 0
    for j in range(NPEND):
        if not pa[k, s, j]: continue
        cnt += 1
        if s == 0 and pe[k, s, j] <= entry + half: return 0
        if s == 1 and pe[k, s, j] >= entry - half: return 0
    rep = -1
    if cnt >= mp:
        worst = -1e18 if s == 0 else 1e18
        for j in range(NPEND):
            if not pa[k, s, j]: continue
            if s == 0 and pe[k, s, j] > worst: worst = pe[k, s, j]; rep = j
            if s == 1 and pe[k, s, j] < worst: worst = pe[k, s, j]; rep = j
        if rep < 0: return 0
        if s == 0 and entry >= worst - half: return 0
        if s == 1 and entry <= worst + half: return 0
    if s == 0 and not (ask < entry): return 0
    if s == 1 and not (bid > entry): return 0
    slD = cfg[k, 10] / 100 * entry; tpD = cfg[k, 11] / 100 * entry
    sl = rnd(entry - slD) if s == 0 else rnd(entry + slD)
    tp = rnd(entry + tpD) if s == 0 else rnd(entry - tpD)
    if cap < 1e8:
        r = risk[k] * abs(entry - sl) / slD
        if openrisk(qa, qf, qr, qs, cfg, risk) + r > cap + 1e-9: return 0
    if rep >= 0: pa[k, s, rep] = False
    for j in range(NPEND):
        if not pa[k, s, j]:
            pa[k, s, j] = True; pe[k, s, j] = entry; ps[k, s, j] = sl; pt[k, s, j] = tp; pset[k, s, j] = t
            return 2 if rep >= 0 else 1
    return 0


def prepare(d, P):
    T = (d.index.values.astype('datetime64[s]').astype(np.int64))
    tfs = ['PERIOD_D1', 'PERIOD_H4', 'PERIOD_H1']
    bid = d[['open', 'high', 'low', 'close']]
    tfk = np.zeros((3, len(d)), np.int64); nb = []; HH = []; LL = []
    for f, tf in enumerate(tfs):
        sec = TFSEC[tf]
        r = bid.resample(f'{sec}s', label='left', closed='left').agg({'high': 'max', 'low': 'min'}).dropna()
        st = r.index.values.astype('datetime64[s]').astype(np.int64)
        tfk[f] = np.searchsorted(st, (T // sec) * sec)
        assert (st[tfk[f]] == (T // sec) * sec).all()
        HH.append(r.high.values); LL.append(r.low.values); nb.append(len(r))
    m = max(nb)
    TFH = np.zeros((3, m)); TFL = np.zeros((3, m))
    for f in range(3): TFH[f, :nb[f]] = HH[f]; TFL[f, :nb[f]] = LL[f]
    tfi = np.array([tfs.index(x) for x in P.TF], np.int64)
    FH = np.zeros((9, m), np.bool_); FL = np.zeros((9, m), np.bool_)
    for k in range(9):
        f = tfi[k]
        a, b = fractals(TFH[f, :nb[f]], TFL[f, :nb[f]], int(P.Right.iloc[k]), int(P.Left.iloc[k]))
        FH[k, :nb[f]] = a; FL[k, :nb[f]] = b
    cfg = np.array([[TFSEC[p.Rescan], TFSEC[p.ExitTF], p.Right, p.Left, p.Search, p.MaxPend, p.ExpiryH, p.MaxPos, p.BuyOff,
                     p.SellOff, p.SL, p.TP, p.TrailDist, p.TrailStart, p.TrailMax, p.SalvTrig, p.SalvExit, p.BETrig, p.BELock]
                    for _, p in P.iterrows()], np.float64)
    arr = [d[c].values.astype(np.float64) for c in ('open', 'high', 'low', 'open_ask', 'high_ask', 'low_ask')]
    return T, arr, tfk, TFH, TFL, FH, FL, tfi, cfg


WHY = {1: 'target', 2: 'stop', 3: 'moved stop', 4: 'salvage'}


def trades_df(out):
    x = pd.DataFrame(out, columns=['k', 'dir', 'open', 'close', 'fill', 'ref', 'exit', 'R', 'why', 'risk'])
    x['strat'] = 'S' + (x.k.astype(int) + 1).astype(str)
    x['open'] = pd.to_datetime(x.open.astype(np.int64), unit='s'); x['close'] = pd.to_datetime(x.close.astype(np.int64), unit='s')
    x['why'] = x.why.astype(int).map(WHY); x['pct'] = x.R * x.risk
    return x.sort_values('close').reset_index(drop=True)


if __name__ == '__main__':
    mq5, src, out = sys.argv[1:4]; os.makedirs(out, exist_ok=True)
    P = presets(mq5); print(P.T, flush=True); P.to_csv(f'{out}/presets_used.csv')
    d = load(src); print('bars', len(d), d.index[0], d.index[-1], flush=True)
    T, A, tfk, TFH, TFL, FH, FL, tfi, cfg = prepare(d, P)
    w = P.MyWeight.values; mine = w / w.sum() * 1.0
    infl = 30.0 * P.XWeight.values / 6.0
    runs = {'MINE+CAP': (mine, 2.5)}
    for name, (risk, cap) in runs.items():
        o, sk, hist, hpos, hpen, req = sim(T, *A, tfk, TFH, TFL, FH, FL, tfi, cfg, np.asarray(risk, np.float64), float(cap))
        pd.DataFrame({'bars_with_total': hist, 'bars_with_positions': hpos, 'bars_with_pendings': hpen}).to_csv(f'{out}/order_counts_{name}.csv')
        pd.Series(req, index=pd.to_datetime((T[0] // 86400 + np.arange(len(req))) * 86400, unit='s'), name='requests').to_csv(f'{out}/requests_per_day_{name}.csv')
        x = trades_df(o); x.to_csv(f'{out}/trades_{name}.csv.gz', index=False)
        print(name, 'trades', len(x), 'fills dropped (no slot)', sk, flush=True)
