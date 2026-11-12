"""MO4 (SMA-20 trend EA on H4) on Dukascopy M1 BID+ASK (rules: SPEC.md, fixed before running).
Usage: python3 mo4.py DUKA_DIR OUTDIR SYM ..."""
import os, sys, numpy as np, pandas as pd
from numba import njit

POINT = {'EURUSD': 1e-5, 'GBPUSD': 1e-5, 'USDJPY': 1e-3, 'XAUUSD': 0.01, 'US100': 0.1, 'GER40': 0.1, 'US500': 0.1}
COMM = {'EURUSD': 0.00007, 'GBPUSD': 0.00007, 'USDJPY': 0.007, 'XAUUSD': 0.07}
SWAP = 0.00008
STOPS = (100, 200, 400)


@njit(cache=True)
def sim(bo, bh, bl, ao, ah, al, tmin, night, h4start, h4dir, sl_d, trail_d, comm, swapf):
    n = len(bo); out = np.zeros((n // 60 + 10, 7)); m = 0
    pos = 0; e = 0.0; sl = 0.0; tp = 0.0; t0 = 0; ei = 0; nights = 0; day = -1; dayR = 0.0
    for i in range(n):
        if night[i] != day: day = night[i]; dayR = 0.0
        if pos != 0 and i > ei and night[i] != night[i - 1]: nights += 1
        if pos == 0 and h4start[i] and h4dir[i] != 0 and dayR > -1.0:
            pos = h4dir[i]; ei = i; t0 = tmin[i]; nights = 0
            if pos == 1: e = ao[i]; sl = e - sl_d; tp = e + 3 * sl_d
            else: e = bo[i]; sl = e + sl_d; tp = e - 3 * sl_d
            entered = True
        else:
            entered = False
        if pos == 0: continue
        x = 0.0; why = 0
        if not entered and tmin[i] - t0 >= 120:
            x = bo[i] if pos == 1 else ao[i]; why = 4
        elif pos == 1:
            if not entered and bo[i] <= sl: x = bo[i]; why = 1
            elif bl[i] <= sl: x = sl; why = 1
            elif bh[i] >= tp: x = tp; why = 3
            elif bh[i] > e and bh[i] - trail_d > sl: sl = bh[i] - trail_d
        else:
            if not entered and ao[i] >= sl: x = ao[i]; why = 1
            elif ah[i] >= sl: x = sl; why = 1
            elif al[i] <= tp: x = tp; why = 3
            elif al[i] < e and al[i] + trail_d < sl: sl = al[i] + trail_d
        if why:
            if why == 1 and ((pos == 1 and sl > e - sl_d + 1e-12) or (pos == -1 and sl < e + sl_d - 1e-12)): why = 2
            r = (pos * (x - e) - comm - swapf * e * nights) / sl_d
            out[m, 0] = ei; out[m, 1] = i; out[m, 2] = pos; out[m, 3] = e; out[m, 4] = x; out[m, 5] = r; out[m, 6] = why
            m += 1; dayR += r; pos = 0
    return out[:m]


def stats(r, years):
    r = np.asarray(r); l = -r[r <= 0].sum(); e = np.cumsum(r)
    return dict(n=len(r), win=round((r > 0).mean() * 100, 1), PF=round(r[r > 0].sum() / l, 2) if l > 0 else np.inf,
                avgR=round(r.mean(), 3), netR=round(r.sum(), 1), R_yr=round(r.sum() / years, 1),
                maxDD=round(float((np.maximum.accumulate(np.r_[0, e])[1:] - e).max()), 1))


if __name__ == '__main__':
    src, out = sys.argv[1], sys.argv[2]; os.makedirs(out, exist_ok=True)
    rows, T = [], []
    for sym in sys.argv[3:]:
        df = pd.read_pickle(f'{src}/{sym}_M1_bidask.pkl')
        df = df[(df.high >= df.low) & (df.high_ask >= df.low_ask) & (df.open_ask >= df.open - 1e-9)]
        srv = df.index.tz_localize('UTC').tz_convert('America/New_York').tz_localize(None) + pd.Timedelta(hours=7)
        k = ~srv.duplicated(); df, srv = df[k], srv[k]
        years = (df.index[-1] - df.index[0]).days / 365.25
        key = srv.floor('4h')
        h4 = pd.DataFrame({'o': df.open.values, 'c': df.close.values}, index=key).groupby(level=0).agg(o=('o', 'first'), c=('c', 'last'))
        sma = h4.c.rolling(20).mean().shift(1)                       # SMA of the 20 completed bars before this one
        d = np.where(h4.o > sma, 1, np.where(h4.o < sma, -1, 0)).astype(np.int8)
        first = np.searchsorted(key.values, h4.index.values)
        h4start = np.zeros(len(df), np.bool_); h4start[first] = True
        h4dir = np.zeros(len(df), np.int8); h4dir[first] = d
        tmin = (srv.values.astype('datetime64[m]').astype(np.int64))
        night = srv.normalize().values.astype('datetime64[D]').astype(np.int64)
        A = [df[c].values for c in ('open', 'high', 'low', 'open_ask', 'high_ask', 'low_ask')]
        for s in STOPS:
            o = sim(*A, tmin, night, h4start, h4dir, s * POINT[sym], 200 * POINT[sym], COMM.get(sym, 0.0), SWAP)
            x = pd.DataFrame(o, columns=['ei', 'xi', 'dir', 'entry', 'exit', 'R', 'why'])
            x['open'] = srv[x.ei.astype(int)]; x['close'] = srv[x.xi.astype(int)]
            y = x.groupby(x.close.dt.year).R.sum(); w = x.why.value_counts(normalize=True).reindex([1, 2, 3, 4], fill_value=0) * 100
            rows.append(dict(sym=sym, stop_points=s, **stats(x.R.values, years), years_pos=f'{(y > 0).sum()}/{len(y)}',
                             pct_stop=round(w[1], 1), pct_trail=round(w[2], 1), pct_tp=round(w[3], 1), pct_time=round(w[4], 1),
                             **{f'R_{k}': round(v, 1) for k, v in y.items()}))
            T.append(x.drop(columns=['ei', 'xi']).assign(sym=sym, stop_points=s))
            print({k: rows[-1][k] for k in ('sym', 'stop_points', 'n', 'win', 'PF', 'R_yr', 'maxDD', 'years_pos',
                                            'pct_stop', 'pct_trail', 'pct_tp', 'pct_time')}, flush=True)
    pd.DataFrame(rows).to_csv(f'{out}/summary.csv', index=False)
    pd.concat(T).to_csv(f'{out}/trades.csv.gz', index=False)
