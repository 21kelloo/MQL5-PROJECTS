"""VWAP + EMA break-and-retest trend strategy on Dukascopy M1 BID+ASK (rules: SPEC.md, fixed before running).
Usage: python3 vwap_ema.py DUKA_DIR OUTDIR SYM ...
Input frames: DUKA_DIR/<SYM>_M1_bidask.pkl from duka_build.py (UTC index; open..close = BID, *_ask = ASK)."""
import os, sys, numpy as np, pandas as pd
from numba import njit

COMM = {'EURUSD': 0.00007, 'GBPUSD': 0.00007, 'USDJPY': 0.007, 'XAUUSD': 0.07}
SWAP = 0.00008
RETEST_WIN, CROSS_WIN = 12, 3


def server_index(idx):
    ny = idx.tz_localize('UTC').tz_convert('America/New_York').tz_localize(None)
    return ny + pd.Timedelta(hours=7)


def bars(df, srv, rule):
    key = srv.floor(rule)
    g = pd.DataFrame({'o': df.open.values, 'h': df.high.values, 'l': df.low.values, 'c': df.close.values,
                      'ah': df.high_ask.values, 'al': df.low_ask.values,
                      'v': (df.volume + df.volume_ask).values}, index=key)
    b = g.groupby(level=0).agg(o=('o', 'first'), h=('h', 'max'), l=('l', 'min'), c=('c', 'last'),
                               ah=('ah', 'max'), al=('al', 'min'), v=('v', 'sum'))
    first = np.searchsorted(key.values, b.index.values)
    return b, np.r_[first[1:], len(key)]


@njit(cache=True)
def signals(c, h, l, ah, al, vwap, ema_x, day, bias):
    n = len(c); sig = np.zeros(n, np.int8); stp = np.zeros(n)
    bdir = 0; bidx = 0
    for r in range(1, n):
        if bdir != 0 and (r - bidx > 12 or day[r] != day[bidx]): bdir = 0
        if bdir == 1:
            if l[r] <= vwap[r] and c[r] > vwap[r]:
                ok = False
                for k in range(max(1, r - 3), r + 1):
                    if ema_x[k - 1] <= vwap[k - 1] and ema_x[k] > vwap[k]: ok = True
                if ok and bias[r] == 1: sig[r] = 1; stp[r] = l[r]
                bdir = 0
            elif c[r] <= vwap[r]: bdir = 0
        elif bdir == -1:
            if h[r] >= vwap[r] and c[r] < vwap[r]:
                ok = False
                for k in range(max(1, r - 3), r + 1):
                    if ema_x[k - 1] >= vwap[k - 1] and ema_x[k] < vwap[k]: ok = True
                if ok and bias[r] == -1: sig[r] = -1; stp[r] = ah[r]
                bdir = 0
            elif c[r] >= vwap[r]: bdir = 0
        if day[r] == day[r - 1]:
            if c[r] > vwap[r] and c[r - 1] <= vwap[r - 1]: bdir = 1; bidx = r
            elif c[r] < vwap[r] and c[r - 1] >= vwap[r - 1]: bdir = -1; bidx = r
    return sig, stp


@njit(cache=True)
def sim(bo, bl, ao, ah, night, k_end, sig, stpA, atr, exL, exS, mode, comm, swapf):
    n = len(bo); K = len(k_end); out = np.zeros((K, 8)); m = 0; k = 0
    pos = 0; e = 0.0; sl = 0.0; risk = 0.0; ei = 0; ek = 0; nights = 0
    for i in range(n):
        entered = False
        while k < K and k_end[k] <= i:
            if pos == 1 and k > ek and exL[k]:
                x = bo[i]; r = (x - e - comm - swapf * e * nights) / risk
                out[m, 0] = ei; out[m, 1] = i; out[m, 2] = 1; out[m, 3] = e; out[m, 4] = x; out[m, 5] = r; out[m, 6] = 1; out[m, 7] = risk; m += 1; pos = 0
            elif pos == -1 and k > ek and exS[k]:
                x = ao[i]; r = (e - x - comm - swapf * e * nights) / risk
                out[m, 0] = ei; out[m, 1] = i; out[m, 2] = -1; out[m, 3] = e; out[m, 4] = x; out[m, 5] = r; out[m, 6] = 1; out[m, 7] = risk; m += 1; pos = 0
            if pos == 0 and sig[k] != 0:
                pos = sig[k]; ek = k; ei = i; nights = 0; entered = True
                if pos == 1:
                    e = ao[i]
                    sl = min(stpA[k], e - 0.5 * atr[k]) if mode == 0 else e - 1.5 * atr[k]
                    risk = e - sl
                else:
                    e = bo[i]
                    sl = max(stpA[k], e + 0.5 * atr[k]) if mode == 0 else e + 1.5 * atr[k]
                    risk = sl - e
            k += 1
        if pos != 0 and not entered and i > 0 and night[i] != night[i - 1]: nights += 1
        if pos == 1:
            x = -1.0
            if not entered and bo[i] <= sl: x = bo[i]
            elif bl[i] <= sl: x = sl
            if x >= 0:
                r = (x - e - comm - swapf * e * nights) / risk
                out[m, 0] = ei; out[m, 1] = i; out[m, 2] = 1; out[m, 3] = e; out[m, 4] = x; out[m, 5] = r; out[m, 6] = 2; out[m, 7] = risk; m += 1; pos = 0
        elif pos == -1:
            x = -1.0
            if not entered and ao[i] >= sl: x = ao[i]
            elif ah[i] >= sl: x = sl
            if x >= 0:
                r = (e - x - comm - swapf * e * nights) / risk
                out[m, 0] = ei; out[m, 1] = i; out[m, 2] = -1; out[m, 3] = e; out[m, 4] = x; out[m, 5] = r; out[m, 6] = 2; out[m, 7] = risk; m += 1; pos = 0
    return out[:m]


def stats(r, years):
    r = np.asarray(r)
    if len(r) == 0: return dict(n=0)
    l = -r[r <= 0].sum(); e = np.cumsum(r)
    return dict(n=len(r), win=round((r > 0).mean() * 100, 1), PF=round(r[r > 0].sum() / l, 2) if l > 0 else np.inf,
                avgR=round(r.mean(), 3), netR=round(r.sum(), 1), R_yr=round(r.sum() / years, 1),
                maxDD=round(float((np.maximum.accumulate(np.r_[0, e])[1:] - e).max()), 1))


if __name__ == '__main__':
    src, out = sys.argv[1], sys.argv[2]; os.makedirs(out, exist_ok=True)
    rows, trades = [], []
    for sym in sys.argv[3:]:
        df = pd.read_pickle(f'{src}/{sym}_M1_bidask.pkl')
        df = df[(df.high >= df.low) & (df.high_ask >= df.low_ask) & (df.open_ask >= df.open - 1e-9)]
        srv = server_index(df.index)
        keep = ~srv.duplicated(); df, srv = df[keep], srv[keep]          # DST fall-back hour repeats in server time
        years = (df.index[-1] - df.index[0]).days / 365.25
        m5, k_end = bars(df, srv, '5min'); h1, _ = bars(df, srv, '1h')
        day = (m5.index.normalize().values.astype('datetime64[D]').astype(np.int64))
        tp = (m5.h + m5.l + m5.c) / 3; v = m5.v.clip(lower=1e-9)
        dkey = m5.index.normalize()
        vwap = ((tp * v).groupby(dkey).cumsum() / v.groupby(dkey).cumsum()).values
        e8 = m5.c.ewm(span=8, adjust=False).mean().values; e9 = m5.c.ewm(span=9, adjust=False).mean().values
        tr = np.maximum(m5.h - m5.l, np.maximum((m5.h - m5.c.shift()).abs(), (m5.l - m5.c.shift()).abs()))
        atr = tr.ewm(alpha=1 / 14, adjust=False).mean().values
        hb = np.where(h1.c.ewm(span=8, adjust=False).mean() > h1.c.ewm(span=20, adjust=False).mean(), 1, -1)
        # last H1 bar completed at the close of each M5 bar: H1 bar starting at floor(close) - 1h
        close_t = m5.index + pd.Timedelta(minutes=5)
        j = np.searchsorted(h1.index.values, (close_t.floor('1h') - pd.Timedelta(hours=1)).values, side='right') - 1
        bias = np.where(j >= 20, hb[np.clip(j, 0, None)], 0).astype(np.int8)
        exL = m5.c.values < e8; exS = m5.c.values > e8
        night = (srv.normalize().values.astype('datetime64[D]').astype(np.int64))
        A = [df.open.values, df.low.values, df.open_ask.values, df.high_ask.values]
        for xname, ex in (('EMA9', e9), ('EMA8', e8)):
            sig, stp = signals(m5.c.values, m5.h.values, m5.l.values, m5.ah.values, m5.al.values, vwap, ex, day, bias)
            sig[:300] = 0
            for mode, sname in ((0, 'A_retest'), (1, 'B_1.5ATR')):
                o = sim(*A, night, k_end.astype(np.int64), sig, stp, atr, exL, exS, mode, COMM.get(sym, 0.0), SWAP)
                x = pd.DataFrame(o, columns=['ei', 'xi', 'dir', 'entry', 'exit', 'R', 'why', 'risk'])
                x['open'] = srv[x.ei.astype(int)]; x['close'] = srv[x.xi.astype(int)]
                y = x.groupby(x.close.dt.year).R.sum()
                hold = (x.close - x.open).dt.total_seconds() / 60
                rows.append(dict(sym=sym, cross=xname, stop=sname, **stats(x.R.values, years),
                                 years_pos=f'{(y > 0).sum()}/{len(y)}', med_hold_min=float(hold.median()),
                                 pct_rule_exit=round((x.why == 1).mean() * 100, 1),
                                 **{f'R_{k}': round(v, 1) for k, v in y.items()}))
                trades.append(x.drop(columns=['ei', 'xi']).assign(sym=sym, cross=xname, stop=sname))
                print({k: rows[-1][k] for k in ('sym', 'cross', 'stop', 'n', 'win', 'PF', 'avgR', 'R_yr', 'maxDD',
                                                'years_pos', 'med_hold_min', 'pct_rule_exit')}, flush=True)
    pd.DataFrame(rows).to_csv(f'{out}/summary.csv', index=False)
    pd.concat(trades).to_csv(f'{out}/trades.csv.gz', index=False)
