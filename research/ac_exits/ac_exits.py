"""ATR candle (SAPSAN AC, XAUUSD) with its current exits vs M15 swing-trailing exits (rules: SPEC.md, fixed before running).
Usage: python3 ac_exits.py SAPSAN_CODE_DIR OUTDIR     (uses ba_sims.load('XAUUSD', 'M1L') = Dukascopy M1 BID+ASK, server time)"""
import os, sys, numpy as np, pandas as pd
from numba import njit

ATR_N, MULT, ZONE, SL_PCT, TP_PCT, MAX_OPEN = 200, 2.5, 25.0, 0.5, 3.5, 3
COMM, SWAP = 0.07, 0.00008
VARIANTS = {'CURRENT': (False, False, None), 'SWING': (True, False, None),
            'SWING+BE': (True, True, None), 'SWING+BE+5R': (True, True, 5.0)}


@njit(cache=True)
def walk(i0, d, entry, sl, tp, BO, BH, BL, AO, AH, AL, T, swc, swl, use_sw, use_be):
    """Returns (exit index, exit price, why: 1 stop, 2 trail/breakeven stop, 3 target, 0 still open)."""
    n = len(BO); risk = (entry - sl) * d; sl0 = sl
    p = np.searchsorted(swc, T[i0], side='right')               # first swing confirmed after the entry bar opened
    mfe = 0.0; be = False
    for i in range(i0, min(n, i0 + 400000)):
        if use_sw:
            while p < len(swc) and swc[p] <= T[i]:
                v = swl[p]
                if d * (v - sl) > 0: sl = v
                p += 1
        if be and d * (entry - sl) > 0: sl = entry
        if d == 1: adv, fav, op = BL[i], BH[i], BO[i]
        else:      adv, fav, op = -AH[i], -AL[i], -AO[i]
        s_, t_ = sl * d, tp * d
        if adv <= s_:
            px = min(s_, op) * d
            why = 1 if abs(sl - sl0) < 1e-9 else 2
            return i, px, why
        if fav >= t_:
            px = (max(t_, op) if i > i0 else t_) * d
            return i, px, 3
        mfe = max(mfe, (fav - entry * d) / risk)
        if use_be and mfe >= 1.0: be = True
    return -1, 0.0, 0


def stats(x):
    r = x.R.values
    if not len(r): return dict(n=0)
    l = -r[r <= 0].sum(); e = np.cumsum(r); yrs = (x.close.max() - x.open.min()).days / 365.25
    y = x.groupby(x.close.dt.year).R.sum()
    return dict(n=len(r), win=round((r > 0).mean() * 100, 1), PF=round(r[r > 0].sum() / l, 2), avgR=round(r.mean(), 3),
                netR=round(r.sum(), 1), R_yr=round(r.sum() / yrs, 1),
                maxDD=round(float((np.maximum.accumulate(np.r_[0, e])[1:] - e).max()), 1),
                years_pos=f'{(y > 0).sum()}/{len(y)}', med_hold_h=round(float(((x.close - x.open).dt.total_seconds() / 3600).median()), 1),
                pct_target=round((x.why == 'target').mean() * 100, 1), pct_trail=round((x.why == 'trail').mean() * 100, 1))


if __name__ == '__main__':
    code, out = sys.argv[1], sys.argv[2]; os.makedirs(out, exist_ok=True)
    sys.path.insert(0, code); import ba_sims as B
    b = B.load('XAUUSD', 'M1L')
    h1 = B.resample(b[['open', 'high', 'low', 'close']], '1h')
    pc = h1.close.shift(1)
    tr = np.maximum(h1.high, pc) - np.minimum(h1.low, pc); tr.iloc[0] = h1.high.iloc[0] - h1.low.iloc[0]
    atr = tr.rolling(ATR_N).mean()
    rng = h1.high - h1.low; pos = (h1.close - h1.low) / rng
    ok = (rng > MULT * atr) & atr.notna() & (rng > 0)
    sig = pd.DataFrame({'dir': np.where(ok & (pos >= 1 - ZONE / 100), 1, np.where(ok & (pos <= ZONE / 100), -1, 0)),
                        'cl': h1.close.values}, index=h1.index)
    sig = sig[sig.dir != 0]; sig['t'] = sig.index + pd.Timedelta(hours=1)
    T = b.index.values.astype('datetime64[ns]').astype(np.int64)
    A = [b[c].values.astype(np.float64) for c in ('open', 'high', 'low', 'open_ask', 'high_ask', 'low_ask')]
    m15 = B.resample(b[['open', 'high', 'low', 'close']], '15min')
    H, L = m15.high.values, m15.low.values
    conf = (m15.index.values.astype('datetime64[ns]').astype(np.int64) + 2 * 15 * 60 * 10 ** 9)   # bar k+1 closed
    lowsw = np.r_[False, (L[1:-1] < L[:-2]) & (L[1:-1] < L[2:]), False]
    highsw = np.r_[False, (H[1:-1] > H[:-2]) & (H[1:-1] > H[2:]), False]
    SW = {1: (conf[lowsw].astype(np.int64), L[lowsw].astype(np.float64)), -1: (conf[highsw].astype(np.int64), H[highsw].astype(np.float64))}
    rows, TT = [], []
    for name, (use_sw, use_be, tp_r) in VARIANTS.items():
        res = []; open_until = []
        for t_sig, d, cl in zip(sig.t.values.astype('datetime64[ns]').astype(np.int64), sig.dir.values, sig.cl.values):
            open_until = [x for x in open_until if x > t_sig]
            if len(open_until) >= MAX_OPEN: continue
            i = np.searchsorted(T, t_sig)
            if i >= len(T) or (T[i] - t_sig) > 3 * 86400 * 10 ** 9: continue
            entry = A[3][i] if d > 0 else A[0][i]
            sl = cl * (1 - d * SL_PCT / 100)
            risk = (entry - sl) * d
            if risk <= 0: continue
            tp = entry + d * tp_r * risk if tp_r else cl * (1 + d * TP_PCT / 100)
            xi, px, why = walk(i, int(d), entry, sl, tp, *A, T, SW[int(d)][0], SW[int(d)][1], use_sw, use_be)
            if xi < 0: continue                                    # still open at the end of the data
            t0, t1 = pd.Timestamp(T[i]), pd.Timestamp(T[xi])
            nights = max(0, (t1.normalize() - t0.normalize()).days)
            R = (px - entry) * d / risk - (COMM + SWAP * entry * nights) / risk
            open_until.append(T[xi])
            res.append(dict(open=t0, close=t1, dir=int(d), entry=entry, exit=px, R=R, risk=risk,
                            why={1: 'stop', 2: 'trail', 3: 'target'}[why]))
        x = pd.DataFrame(res); x['variant'] = name; TT.append(x)
        for per, a, bb in (('2008-2019', '2008-01-01', '2020-01-01'), ('2020-2026', '2020-01-01', '2027-01-01')):
            s = x[(x.open >= a) & (x.open < bb)]
            rows.append(dict(variant=name, period=per, **stats(s))); print(rows[-1], flush=True)
    pd.DataFrame(rows).to_csv(f'{out}/summary.csv', index=False)
    pd.concat(TT).to_csv(f'{out}/trades.csv.gz', index=False)
