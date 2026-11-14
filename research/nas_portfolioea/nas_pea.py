"""PortfolioEA NAS strategies (ORB Trial 39/16/6, VWAP Pullback) on Dukascopy US100 M1 BID+ASK. Rules: SPEC.md.
Usage: python3 nas_pea.py SAPSAN_CODE_DIR OUTDIR      (data: ba_sims.load('US100', 'M1A'), server time = NY + 7 h)"""
import os, sys, numpy as np, pandas as pd
from numba import njit

ORB = {'T39': (50.0, 60.0, 4), 'T16': (90.0, 65.0, 2), 'T6': (50.0, 40.0, 4)}       # stop pts, target pts, max trades/day
OR_START, OR_END, CUTOFF, FCLOSE = 16 * 60 + 30, 16 * 60 + 45, 22 * 60 + 30, 22 * 60 + 55
VW_NOTRADE, VW_SL, VW_TPL, VW_TPS, VW_THR = 17 * 60 + 30, 80.0, 40.0, 50.0, 0.10


@njit(cache=True)
def rec(out, nt, a, b, c, d, e, f, g):
    out[nt, 0] = a; out[nt, 1] = b; out[nt, 2] = c; out[nt, 3] = d; out[nt, 4] = e; out[nt, 5] = f; out[nt, 6] = g
    return nt + 1


@njit(cache=True)
def _exit_check(isopen, d, sl, tp, bo, bh, bl, ao, ah, al, at_open):
    """Returns (closed, price). Longs on BID, shorts on ASK. at_open: gap check only."""
    if d == 1:
        if at_open:
            if bo <= sl: return True, bo
            if bo >= tp: return True, bo
            return False, 0.0
        if bl <= sl: return True, sl
        if bh >= tp: return True, tp
    else:
        if at_open:
            if ao >= sl: return True, ao
            if ao <= tp: return True, ao
            return False, 0.0
        if ah >= sl: return True, sl
        if al <= tp: return True, tp
    return False, 0.0


@njit(cache=True)
def sim_orb(T, MIN, DAY, BO, BH, BL, BC, AO, AH, AL, slp, tpp, maxtr):
    n = len(T); out = np.zeros((20000, 7)); nt = 0            # open_t, close_t, dir, entry, exit, R, why(1 sl 2 tp 3 time)
    day = -1; orH = -1e18; orL = 1e18; orOk = False; trades = 0; losses = 0
    pos = 0; ent = 0.0; sl = 0.0; tp = 0.0; topen = 0
    m5k = -1; c5 = 0.0; prevc5 = 0.0; havec5 = False
    for i in range(n):
        t = T[i]; mn = MIN[i]
        # broker gap exits at the open tick
        if pos != 0:
            cl, px = _exit_check(True, pos, sl, tp, BO[i], BH[i], BL[i], AO[i], AH[i], AL[i], True)
            if cl:
                R = pos * (px - ent) / slp; nt = rec(out, nt, topen, t, pos, ent, px, R, 1.0 if R < 0 else 2.0)
                if R < 0: losses += 1
                pos = 0
        # new server day
        if DAY[i] != day:
            day = DAY[i]; orH = -1e18; orL = 1e18; orOk = False; trades = 0; losses = 0
        # new M5 bar -> previous M5 close is "bar 1"
        k = t // 300
        newbar = k != m5k
        if newbar:
            if m5k >= 0: prevc5 = c5; havec5 = True
            m5k = k
        # opening range from 16:45 (M1 bars 16:30..16:44 of today = the M5 bars 16:30, 16:35, 16:40)
        if mn >= OR_END and not orOk:
            j = i - 1; hi = -1e18; lo = 1e18; found = False
            while j >= 0 and DAY[j] == day and MIN[j] >= OR_START:
                if MIN[j] < OR_END:
                    if BH[j] > hi: hi = BH[j]
                    if BL[j] < lo: lo = BL[j]
                    found = True
                j -= 1
            if found: orH = hi; orL = lo; orOk = True
        # signal on the close of the previous M5 bar
        if newbar and havec5 and orOk and pos == 0:
            d = 0
            if prevc5 > orH: d = 1
            elif prevc5 < orL: d = -1
            if d != 0 and mn >= OR_END and mn < CUTOFF and trades < maxtr and losses < 2:
                ent = AO[i] if d == 1 else BO[i]
                sl = ent - d * slp; tp = ent + d * tpp; pos = d; topen = t; trades += 1
        # force close
        if pos != 0 and mn >= FCLOSE:
            px = BO[i] if pos == 1 else AO[i]
            R = pos * (px - ent) / slp; nt = rec(out, nt, topen, t, pos, ent, px, R, 3.0)
            if R < 0: losses += 1
            pos = 0
        # inside the bar
        if pos != 0:
            cl, px = _exit_check(True, pos, sl, tp, BO[i], BH[i], BL[i], AO[i], AH[i], AL[i], False)
            if cl:
                R = pos * (px - ent) / slp; nt = rec(out, nt, topen, t, pos, ent, px, R, 1.0 if R < 0 else 2.0)
                if R < 0: losses += 1
                pos = 0
        c5 = BC[i]                                             # running close of the forming M5 bar
    return out[:nt]


@njit(cache=True)
def sim_vwap(T, MIN, DAY, BO, BH, BL, BC, VOL, AO, AH, AL):
    n = len(T); out = np.zeros((40000, 7)); nt = 0
    # completed M15 bars of the whole history (start time, H, L, C, V), built on the fly
    M = 400000; ms = np.zeros(M, np.int64); mh = np.zeros(M); ml = np.zeros(M); mc = np.zeros(M); mv = np.zeros(M); nm = 0
    k15 = -1; fh = 0.0; fl = 0.0; fc = 0.0; fv = 0.0; fst = 0                  # forming M15 bar (completed M1 bars only)
    k5 = -1; o5 = 0.0; c5 = 0.0; po5 = 0.0; pc5 = 0.0; have5 = False
    sessDay = -1; state = 0; bias = 0; trades = 0; losses = 0                   # state 0 neutral, 1 waiting
    sPV = 0.0; sV = 0.0; vcur = 0.0; vprev = 0.0
    pos = 0; ent = 0.0; sl = 0.0; tp = 0.0; topen = 0
    for i in range(n):
        t = T[i]; mn = MIN[i]
        if pos != 0:
            cl, px = _exit_check(True, pos, sl, tp, BO[i], BH[i], BL[i], AO[i], AH[i], AL[i], True)
            if cl:
                R = pos * (px - ent) / VW_SL; nt = rec(out, nt, topen, t, pos, ent, px, R, 1.0 if R < 0 else 2.0)
                if R < 0: losses += 1
                else: losses = 0
                pos = 0
        # roll bars
        kk = t // 900; new15 = kk != k15
        if new15:
            if k15 >= 0:
                ms[nm] = fst; mh[nm] = fh; ml[nm] = fl; mc[nm] = fc; mv[nm] = fv; nm += 1
            k15 = kk; fst = kk * 900; fh = BO[i]; fl = BO[i]; fc = BO[i]; fv = 0.0
        k = t // 300; new5 = k != k5
        if new5:
            if k5 >= 0: po5 = o5; pc5 = c5; have5 = True
            k5 = k; o5 = BO[i]
        sopen = (t // 86400) * 86400 + OR_START * 60                  # today's 16:30 server
        # daily reset
        if DAY[i] != sessDay and mn >= OR_START:
            sessDay = DAY[i]; state = 0; bias = 0; trades = 0; losses = 0
        # trend engine on a new M15 bar
        if new15 and nm > 0:
            sPV = 0.0; sV = 0.0; vc = 0.0; vp = 0.0; cnt = 0
            j0 = nm - 1
            while j0 >= 0 and ms[j0] >= sopen: j0 -= 1
            for j in range(j0 + 1, nm):
                tpx = (mh[j] + ml[j] + mc[j]) / 3.0
                sPV += tpx * mv[j]; sV += mv[j]; vp = vc; vc = sPV / sV if sV > 0 else 0.0; cnt += 1
            if cnt == 0: sPV = 0.0; sV = 0.0; vcur = 0.0; vprev = 0.0
            else: vcur = vc; vprev = vp if cnt > 1 else vc
            nb = 0
            if nm >= 5 and ms[nm - 5] >= sopen:
                c1 = mc[nm - 1]; r = mc[nm - 5]; pct = (c1 - r) / r * 100.0 if r != 0 else 0.0
                if c1 > vcur and vcur > vprev and pct >= VW_THR: nb = 1
                elif c1 < vcur and vcur < vprev and pct <= -VW_THR: nb = -1
            if nb != bias:
                state = 0 if nb == 0 else 1; bias = nb
        # pullback on a new M5 bar
        if new5 and have5 and state == 1:
            tp0 = (max(fh, BO[i]) + min(fl, BO[i]) + BO[i]) / 3.0
            sv2 = sV + fv; live = (sPV + tp0 * fv) / sv2 if sv2 > 0 else vcur
            ok = (bias == 1 and pc5 < po5 and pc5 > live) or (bias == -1 and pc5 > po5 and pc5 < live)
            if ok:
                if pos == 0 and mn >= VW_NOTRADE and mn < CUTOFF and trades < 4 and losses < 2:
                    d = bias; ent = AO[i] if d == 1 else BO[i]
                    sl = ent - d * VW_SL; tp = ent + d * (VW_TPL if d == 1 else VW_TPS); pos = d; topen = t; trades += 1
                state = 1
        if pos != 0 and mn >= FCLOSE:
            px = BO[i] if pos == 1 else AO[i]
            R = pos * (px - ent) / VW_SL; nt = rec(out, nt, topen, t, pos, ent, px, R, 3.0)
            if R < 0: losses += 1
            else: losses = 0
            pos = 0
        if pos != 0:
            cl, px = _exit_check(True, pos, sl, tp, BO[i], BH[i], BL[i], AO[i], AH[i], AL[i], False)
            if cl:
                R = pos * (px - ent) / VW_SL; nt = rec(out, nt, topen, t, pos, ent, px, R, 1.0 if R < 0 else 2.0)
                if R < 0: losses += 1
                else: losses = 0
                pos = 0
        # this M1 bar is finished: add it to the forming M15 / M5 bars
        if BH[i] > fh: fh = BH[i]
        if BL[i] < fl: fl = BL[i]
        fc = BC[i]; fv += VOL[i]; c5 = BC[i]
    return out[:nt]


def frame(out, name):
    x = pd.DataFrame(out, columns=['open', 'close', 'dir', 'entry', 'exit', 'R', 'why'])
    x['open'] = pd.to_datetime(x.open.astype(np.int64), unit='s'); x['close'] = pd.to_datetime(x.close.astype(np.int64), unit='s')
    x['why'] = x.why.map({1.0: 'stop', 2.0: 'target', 3.0: 'time'}); x['strat'] = name
    return x


if __name__ == '__main__':
    code, out = sys.argv[1], sys.argv[2]; os.makedirs(out, exist_ok=True)
    sys.path.insert(0, code); import ba_sims as B
    d = B.load('US100', 'M1A')
    print('bars', len(d), d.index[0], d.index[-1], flush=True)
    T = d.index.values.astype('datetime64[s]').astype(np.int64)
    MIN = ((T % 86400) // 60).astype(np.int64); DAY = (T // 86400).astype(np.int64)
    a = {c: d[c].values.astype(np.float64) for c in ('open', 'high', 'low', 'close', 'volume', 'open_ask', 'high_ask', 'low_ask')}
    res = []
    for nm, (s, t, m) in ORB.items():
        res.append(frame(sim_orb(T, MIN, DAY, a['open'], a['high'], a['low'], a['close'], a['open_ask'], a['high_ask'], a['low_ask'], s, t, m), 'ORB_' + nm))
    res.append(frame(sim_vwap(T, MIN, DAY, a['open'], a['high'], a['low'], a['close'], a['volume'], a['open_ask'], a['high_ask'], a['low_ask']), 'VWAP'))
    x = pd.concat(res, ignore_index=True); x.to_csv(f'{out}/trades.csv.gz', index=False)
    print(x.groupby('strat').R.agg(['size', 'sum']).round(1))
