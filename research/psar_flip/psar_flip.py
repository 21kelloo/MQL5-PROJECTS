"""PSAR flip stop-order strategy on Dukascopy M1 BID+ASK (rules: SPEC.md, fixed before running).
Usage: python3 psar_flip.py DUKA_DIR OUTDIR SYM[:PIP] ...    e.g. XAUUSD:0.1 XAUUSD:0.01 EURUSD:0.0001
Input frames: DUKA_DIR/<SYM>_M1_bidask.pkl from duka_build.py (UTC index; open..close = BID, *_ask = ASK)."""
import os, sys, numpy as np, pandas as pd
from numba import njit

TFS = {'M1': 1, 'M5': 5, 'M15': 15, 'M30': 30, 'H1': 60, 'H4': 240}
COMM = {'EURUSD': 0.00007, 'GBPUSD': 0.00007, 'USDJPY': 0.007, 'XAUUSD': 0.07}
SWAP = 0.00008
SL_P, TP_P, STEP_P = 40, 400, 1


@njit(cache=True)
def psar(h, l, step, mx):
    n = len(h); up = np.zeros(n, np.int8); sar = np.zeros(n)
    u = True; sar[0] = l[0]; ep = h[0]; af = step; up[0] = 1
    for i in range(1, n):
        s = sar[i - 1] + af * (ep - sar[i - 1])
        if u:
            s = min(s, l[i - 1]) if i < 2 else min(s, l[i - 1], l[i - 2])
            if l[i] < s:
                u = False; s = ep; ep = l[i]; af = step
            elif h[i] > ep:
                ep = h[i]; af = min(af + step, mx)
        else:
            s = max(s, h[i - 1]) if i < 2 else max(s, h[i - 1], h[i - 2])
            if h[i] > s:
                u = True; s = ep; ep = h[i]; af = step
            elif l[i] < ep:
                ep = l[i]; af = min(af + step, mx)
        sar[i] = s; up[i] = 1 if u else 0
    return up


@njit(cache=True)
def rec(out, m, a, b, c, d, e, f, g):
    out[m, 0] = a; out[m, 1] = b; out[m, 2] = c; out[m, 3] = d; out[m, 4] = e; out[m, 5] = f; out[m, 6] = g


@njit(cache=True)
def sim(bo, bh, bl, ao, ah, al, hour, night, k_end, flip_any, sig, lvl, sl_d, tp_d, tr_d, step, comm, swapf):
    # k_end[k] = first M1 index after TF bar k; events processed before M1 bar k_end[k]
    n = len(bo); K = len(k_end)
    out = np.zeros((K, 7))     # entry_i, exit_i, dir, entry, exit, R, why(1 stop, 2 trail, 3 target, 4 gap)
    m = 0; k = 0
    pend = 0; plev = 0.0
    pos = 0; e = 0.0; sl = 0.0; tp = 0.0; ei = 0; nights = 0
    for i in range(n):
        while k < K and k_end[k] <= i:
            if flip_any[k]: pend = 0
            if pos == 0 and sig[k] != 0: pend = sig[k]; plev = lvl[k]
            k += 1
        if pend != 0 and (hour[i] >= 18 or hour[i] < 4): pend = 0
        if pos != 0 and i > 0 and night[i] != night[i - 1]: nights += 1
        if pos == 0 and pend != 0:
            if pend == 1 and ah[i] >= plev:
                pos = 1; e = max(plev, ao[i]); sl = e - sl_d; tp = e + tp_d; ei = i; nights = 0; pend = 0
                if bl[i] <= sl:
                    rec(out, m, ei, i, 1, e, sl, -1.0 - comm / sl_d, 1); m += 1; pos = 0
                continue
            if pend == -1 and bl[i] <= plev:
                pos = -1; e = min(plev, bo[i]); sl = e + sl_d; tp = e - tp_d; ei = i; nights = 0; pend = 0
                if ah[i] >= sl:
                    rec(out, m, ei, i, -1, e, sl, -1.0 - comm / sl_d, 1); m += 1; pos = 0
                continue
        if pos == 1:
            x = 0.0; why = 0
            if bo[i] <= sl: x = bo[i]; why = 4
            elif bl[i] <= sl: x = sl; why = 1 if sl < e else 2
            elif bh[i] >= tp: x = tp; why = 3
            if why:
                r = (x - e - comm - swapf * e * nights) / sl_d
                rec(out, m, ei, i, 1, e, x, r, why); m += 1; pos = 0
            elif bh[i] - e >= tr_d:
                ns = np.floor((bh[i] - tr_d - e) / step) * step + e
                if ns >= sl + step: sl = ns
        elif pos == -1:
            x = 0.0; why = 0
            if ao[i] >= sl: x = ao[i]; why = 4
            elif ah[i] >= sl: x = sl; why = 1 if sl > e else 2
            elif al[i] <= tp: x = tp; why = 3
            if why:
                r = (e - x - comm - swapf * e * nights) / sl_d
                rec(out, m, ei, i, -1, e, x, r, why); m += 1; pos = 0
            elif e - al[i] >= tr_d:
                ns = e - np.floor((e - al[i] - tr_d) / step) * step
                if ns <= sl - step: sl = ns
    return out[:m]


def tf_bars(d, minutes):
    key = (d['t'] // (minutes * 60_000_000_000))
    g = pd.DataFrame({'key': key, 'h': d['bh'], 'l': d['bl'], 'c': d['bc'], 'ah': d['ah'], 'v': d['v']})
    a = g.groupby('key', sort=True).agg(h=('h', 'max'), l=('l', 'min'), c=('c', 'last'), ah=('ah', 'max'), v=('v', 'sum'))
    first = np.searchsorted(key, a.index.values)           # first M1 index of each TF bar
    k_end = np.r_[first[1:], len(key)]
    return a, k_end


def signals(a, k_end, hour_of_close, filt):
    up = psar(a.h.values, a.l.values, 0.02, 0.2)
    flip = np.r_[False, up[1:] != up[:-1]]
    dr = np.where(up == 1, 1, -1).astype(np.int8)
    ok = flip & (hour_of_close >= 4) & (hour_of_close < 18)
    if filt:
        c = a.c
        ema = c.ewm(span=200, adjust=False).mean().values
        tr = np.maximum(a.h - a.l, np.maximum((a.h - c.shift()).abs(), (a.l - c.shift()).abs()))
        atr = tr.ewm(alpha=1 / 14, adjust=False).mean()
        atr_ok = (atr > atr.rolling(100).median()).values
        vol_ok = (a.v > a.v.shift(1).rolling(20).mean()).values
        trend_ok = np.where(dr == 1, c.values > ema, c.values < ema)
        ok = ok & atr_ok & vol_ok & trend_ok
    ok[:220] = False                                        # warm-up for EMA200 / ATR median, same for both sets
    sig = np.where(ok, dr, 0).astype(np.int8)
    lvl = np.where(dr == 1, a.ah.values, a.l.values)
    return flip, sig, lvl


def stats(r, years):
    r = np.asarray(r); n = len(r)
    if n == 0: return dict(n=0)
    l = -r[r <= 0].sum(); e = np.cumsum(r)
    return dict(n=n, win=round((r > 0).mean() * 100, 1), PF=round(r[r > 0].sum() / l, 2) if l > 0 else np.inf,
                avgR=round(r.mean(), 3), netR=round(r.sum(), 1), R_yr=round(r.sum() / years, 1),
                maxDD=round(float((np.maximum.accumulate(np.r_[0, e])[1:] - e).max()), 1))


if __name__ == '__main__':
    src, out = sys.argv[1], sys.argv[2]; os.makedirs(out, exist_ok=True)
    rows, trades = [], []
    for spec in sys.argv[3:]:
        sym, pip = spec.split(':'); pip = float(pip)
        df = pd.read_pickle(f'{src}/{sym}_M1_bidask.pkl')
        df = df[(df.high >= df.low) & (df.high_ask >= df.low_ask) & (df.open_ask >= df.open - 1e-9)]
        t = df.index.values.astype('datetime64[ns]').astype(np.int64)
        d = dict(t=t, bh=df.high.values, bl=df.low.values, bc=df.close.values, ah=df.high_ask.values,
                 v=(df.volume + df.volume_ask).values)
        hour = df.index.hour.values.astype(np.int64)
        night = ((t - 21 * 3_600_000_000_000) // 86_400_000_000_000).astype(np.int64)
        years = (df.index[-1] - df.index[0]).days / 365.25
        A = [df[c].values.astype(np.float64) for c in ('open', 'high', 'low', 'open_ask', 'high_ask', 'low_ask')]
        for tf, mins in TFS.items():
            a, k_end = tf_bars(d, mins)
            close_t = pd.to_datetime((a.index.values + 1) * mins * 60_000_000_000)
            hclose = (close_t.hour + close_t.minute / 60.0).values
            for filt in (False, True):
                flip, sig, lvl = signals(a, k_end, hclose, filt)
                for trail in (10, 6):
                    o = sim(*A, hour, night, k_end.astype(np.int64), flip, sig, lvl.astype(np.float64),
                            SL_P * pip, TP_P * pip, trail * pip, STEP_P * pip, COMM.get(sym, 0.0), SWAP)
                    x = pd.DataFrame(o, columns=['ei', 'xi', 'dir', 'entry', 'exit', 'R', 'why'])
                    x['open'] = df.index[x.ei.astype(int)]; x['close'] = df.index[x.xi.astype(int)]
                    y = x.groupby(x.close.dt.year).R.sum()
                    w = x.why.value_counts(normalize=True).reindex([1, 2, 3, 4], fill_value=0) * 100
                    rows.append(dict(sym=sym, pip=pip, tf=tf, filters='all' if filt else 'none', trail=trail,
                                     **stats(x.R.values, years), years_pos=f'{(y > 0).sum()}/{len(y)}',
                                     pct_stop=round(w[1] + w[4], 1), pct_trail=round(w[2], 1), pct_target=round(w[3], 1),
                                     **{f'R_{k}': round(v, 1) for k, v in y.items()}))
                    x[['open', 'close', 'dir', 'entry', 'exit', 'R', 'why']].assign(
                        sym=sym, pip=pip, tf=tf, filters=rows[-1]['filters'], trail=trail).pipe(trades.append)
                    print({k: rows[-1][k] for k in ('sym', 'pip', 'tf', 'filters', 'trail', 'n', 'win', 'PF', 'R_yr',
                                                    'maxDD', 'years_pos', 'pct_target')}, flush=True)
    tag = '_'.join(s.replace(':', '-') for s in sys.argv[3:])
    pd.DataFrame(rows).to_csv(f'{out}/summary_{tag}.csv', index=False)
    pd.concat(trades).to_csv(f'{out}/trades_{tag}.csv.gz', index=False)
