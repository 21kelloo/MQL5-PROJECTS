"""Reel ORB on MNQ (SPEC.md). Usage: python3 orb.py DATA/MNQ_1m.pkl OUTDIR"""
import sys, os, numpy as np, pandas as pd
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'pine_6am_mnq'))
import pine6am as P

NY = 'America/New_York'; TF = 15; K_ATR, N_ATR, TPR = 1.5, 14, 0.5


def atr_rma(h, l, c, n):
    pc = np.r_[np.nan, c[:-1]]
    tr = np.nanmax(np.c_[h - l, np.abs(h - pc), np.abs(l - pc)], axis=1); tr[0] = h[0] - l[0]
    a = np.full(len(tr), np.nan); a[n - 1] = tr[:n].mean()                    # Pine ta.rma seed = SMA of first n
    for i in range(n, len(tr)): a[i] = (a[i - 1] * (n - 1) + tr[i]) / n
    return a


def run(m, magnify):
    b = P.resample(m, TF); t = b.index.tz_convert(NY); tl = t.tz_localize(None)
    O, H, L, C, I0, I1 = (b[c].values for c in ('open', 'high', 'low', 'close', 'i0', 'i1'))
    mO, mH, mL, mC = (m[c].values for c in ('open', 'high', 'low', 'close'))
    atr = atr_rma(H, L, C, N_ATR)
    hm = tl.hour * 60 + tl.minute; day = tl.normalize()
    rows = []; info = dict(days=0, skipped_vol=0, no_signal=0, r_le0=0)
    idx = np.nonzero(hm == 9 * 60 + 15)[0]
    for r in idx:
        info['days'] += 1
        rh, rl = H[r], L[r]
        if not (rh - rl > 0) or np.isnan(atr[r]): continue
        if rh - rl > K_ATR * atr[r]: info['skipped_vol'] += 1; continue
        j = r + 1; sig = None
        while j < len(b) and day[j] == day[r] and hm[j] <= 15 * 60 + 30:
            if C[j] > rh: sig = 1; break
            if C[j] < rl: sig = -1; break
            j += 1
        if sig is None or j + 1 >= len(b) or day[j + 1] != day[r]: info['no_signal'] += 1; continue
        sl = L[j] if sig == 1 else H[j]; R = (C[j] - sl) * sig
        if R <= 0: info['r_le0'] += 1; continue
        tp = C[j] + sig * TPR * R
        s = P.Sim(); s.pos = sig; s.ep = O[j + 1]; s.et = b.index[j + 1]; s.ex = {'L': (sl, tp), 'S': None} if sig == 1 else {'L': None, 'S': (sl, tp)}
        k = j + 1
        while s.pos != 0 and k < len(b):
            s.t = b.index[k]
            if day[k] != day[r] or hm[k] >= 16 * 60:                      # flat at the 16:00 bar open
                s.close(O[k], 'flat'); break
            if magnify:
                pts = []
                for q in range(I0[k], I1[k] + 1): pts += P.path_ohlc(mO[q], mH[q], mL[q], mC[q])
            else:
                pts = P.path_ohlc(O[k], H[k], L[k], C[k])
            s.walk(pts); k += 1
        tr = s.trades[0]
        rows.append(dict(day=day[r], open=tr[0], close=tr[1], dir=sig, entry=tr[3], exit=tr[4], why=tr[5], sl=sl, tp=tp,
                         R_plan=R, range=rh - rl, atr=atr[r]))
    return pd.DataFrame(rows), info


if __name__ == '__main__':
    m = pd.read_pickle(sys.argv[1]); out = sys.argv[2]; os.makedirs(out, exist_ok=True)
    for mg in (False, True):
        x, inf = run(m, mg); v = 'mag' if mg else 'tv'
        x.to_csv(f'{out}/trades_{v}.csv.gz', index=False); print(v, inf, 'trades', len(x), flush=True)
