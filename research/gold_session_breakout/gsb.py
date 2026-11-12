"""Gold Session Breakout on Dukascopy XAUUSD M1 BID+ASK (rules: SPEC.md, fixed before running).
Usage: python3 gsb.py PATH_TO_XAUUSD_M1_bidask.pkl OUTDIR"""
import os, sys, numpy as np, pandas as pd

COMM = 0.07


def clock(idx, mode):
    if mode == 'SRV':
        return idx.tz_localize('UTC').tz_convert('America/New_York').tz_localize(None) + pd.Timedelta(hours=7)
    return idx + pd.Timedelta(hours=2)


def h4_bias(df, loc):
    """Bias per M1 bar from confirmed H4 Williams fractals (2 bars each side), BID prices, local clock."""
    key = loc.floor('4h')
    h4 = pd.DataFrame({'h': df.high.values, 'l': df.low.values}, index=key).groupby(level=0).agg(h=('h', 'max'), l=('l', 'min'))
    H, L, T = h4.h.values, h4.l.values, h4.index
    n = len(H); state = np.zeros(n, np.int8)        # bias known at the CLOSE of bar j (uses fractals confirmed by then)
    sh, sl = [], []
    for j in range(n):
        c = j - 2                                     # candidate fractal bar confirmed at close of bar j
        if c >= 2:
            if H[c] > max(H[c - 2], H[c - 1], H[c + 1], H[c + 2]): sh.append(H[c])
            if L[c] < min(L[c - 2], L[c - 1], L[c + 1], L[c + 2]): sl.append(L[c])
        if len(sh) >= 2 and len(sl) >= 2:
            if sh[-1] > sh[-2] and sl[-1] > sl[-2]: state[j] = 1
            elif sh[-1] < sh[-2] and sl[-1] < sl[-2]: state[j] = -1
    close_t = T + pd.Timedelta(hours=4)
    return pd.Series(state, index=close_t)            # value valid from close_t onward


def run(df, mode, use_bias):
    loc = clock(df.index, mode)
    bias = h4_bias(df, loc) if use_bias else None
    d = df.copy(); d.index = loc; d = d[~d.index.duplicated()]
    out = []
    for day, g in d.groupby(d.index.date):
        m = g.index.hour * 60 + g.index.minute
        rng = g[(m >= 185) & (m < 365)]
        if len(rng) < 150: continue
        hi, lo = rng.high.max(), rng.low.min()
        ses = g[(m >= 365) & (m < 1135)]; exit_bar = g[m >= 1135]
        if len(ses) == 0: continue
        t0 = pd.Timestamp(day) + pd.Timedelta(minutes=365)
        if use_bias:
            j = bias.index.searchsorted(t0, side='right') - 1
            b = int(bias.iloc[j]) if j >= 0 else 0
            if b == 0: continue
        else:
            b = 0
        allow_long, allow_short = b in (0, 1), b in (0, -1)
        pos = 0; e = 0.0; sl = 0.0; ti = None
        O, BL, AO, AH, BO = ses.open.values, ses.low.values, ses.open_ask.values, ses.high_ask.values, ses.open.values
        AO_, BH = ses.open_ask.values, ses.high.values
        res = None
        for i in range(len(ses)):
            if pos == 0:
                lt = allow_long and AH[i] >= hi
                st = allow_short and BL[i] <= lo
                if lt and st:            # both touched in one minute: take the side whose level is nearer the open
                    lt = (hi - AO_[i]) <= (BO[i] - lo); st = not lt
                if lt:
                    pos = 1; e = max(hi, AO_[i]); sl = e * 0.99; ti = ses.index[i]
                    if BL[i] <= sl: res = (1, e, sl, 'stop', ti, ses.index[i]); break
                    continue
                if st:
                    pos = -1; e = min(lo, BO[i]); sl = e * 1.01; ti = ses.index[i]
                    if AH[i] >= sl: res = (-1, e, sl, 'stop', ti, ses.index[i]); break
                    continue
            elif pos == 1:
                if BO[i] <= sl: res = (1, e, BO[i], 'stop', ti, ses.index[i]); break
                if BL[i] <= sl: res = (1, e, sl, 'stop', ti, ses.index[i]); break
            else:
                if AO_[i] >= sl: res = (-1, e, AO_[i], 'stop', ti, ses.index[i]); break
                if AH[i] >= sl: res = (-1, e, sl, 'stop', ti, ses.index[i]); break
        if res is None and pos != 0:
            if len(exit_bar): x = exit_bar.open.iloc[0] if pos == 1 else exit_bar.open_ask.iloc[0]; tx = exit_bar.index[0]
            else: x = ses.close.iloc[-1] if pos == 1 else ses.close_ask.iloc[-1]; tx = ses.index[-1]
            res = (pos, e, x, 'time', ti, tx)
        if res:
            dr, e, x, why, ti, tx = res
            risk = e * 0.01
            out.append(dict(day=pd.Timestamp(day), dir=dr, entry=e, exit=x, why=why, open=ti, close=tx,
                            range_hi=hi, range_lo=lo, bias=b, R=(dr * (x - e) - COMM) / risk))
    return pd.DataFrame(out)


def stats(x, years):
    r = x.R.values; l = -r[r <= 0].sum(); e = np.cumsum(r); y = x.groupby(x.day.dt.year).R.sum()
    return dict(n=len(r), win=round((r > 0).mean() * 100, 1), PF=round(r[r > 0].sum() / l, 2), avgR=round(r.mean(), 3),
                netR=round(r.sum(), 1), R_yr=round(r.sum() / years, 1),
                maxDD=round(float((np.maximum.accumulate(np.r_[0, e])[1:] - e).max()), 1),
                years_pos=f'{(y > 0).sum()}/{len(y)}', pct_stop=round((x.why == 'stop').mean() * 100, 1),
                long_share=round((x.dir == 1).mean() * 100, 1), **{f'R_{k}': round(v, 2) for k, v in y.items()})


if __name__ == '__main__':
    src, out = sys.argv[1], sys.argv[2]; os.makedirs(out, exist_ok=True)
    df = pd.read_pickle(src)
    df = df[(df.high >= df.low) & (df.high_ask >= df.low_ask) & (df.open_ask >= df.open - 1e-9)]
    years = (df.index[-1] - df.index[0]).days / 365.25
    rows, T = [], []
    for mode in ('SRV', 'GMT2'):
        for ub in (True, False):
            x = run(df, mode, ub); x['clock'] = mode; x['bias_filter'] = ub; T.append(x)
            rows.append(dict(clock=mode, bias_filter='H4 structure' if ub else 'none', **stats(x, years)))
            print(rows[-1], flush=True)
    pd.DataFrame(rows).to_csv(f'{out}/summary.csv', index=False)
    pd.concat(T).to_csv(f'{out}/trades.csv.gz', index=False)
