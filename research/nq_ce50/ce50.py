"""'CE 50 % model' on Dukascopy US100 M1 BID+ASK (rules: SPEC.md, fixed before running).
Usage: python3 ce50.py PATH_TO_US100_M1_bidask.pkl OUTDIR"""
import os, sys, numpy as np, pandas as pd

VARIANTS = {'MAIN': 1, 'W2': 2, 'FIXED': 0}


def trade_day(g, w):
    m = g.index.hour * 60 + g.index.minute
    rng = g[(m >= 510) & (m < 570)]
    sigb = g[(m >= 570) & (m < 573)]
    if len(rng) < 50 or len(sigb) < 3: return None
    hi, lo = rng.mh.max(), rng.ml.min(); mid = (hi + lo) / 2
    c = sigb.mc.iloc[-1]
    if c == mid: return None
    dr = 1 if c > mid else -1
    ses = g[(m >= 573) & (m < 960)]
    if len(ses) == 0 or (ses.index[0].hour * 60 + ses.index[0].minute) != 573: return None
    e = ses.open_ask.iloc[0] if dr == 1 else ses.open.iloc[0]
    sl = lo if dr == 1 else hi
    risk = dr * (e - sl)
    if risk <= 0: return None
    # 15-min mid bars from 08:30 (aligned to the quarter hour), for swings
    q = g[(m >= 510) & (m < 960)]
    b15 = q.groupby(q.index.floor('15min')).agg(h=('mh', 'max'), l=('ml', 'min'))
    conf = {}                                   # confirmation time -> swing level
    if w > 0:
        H, L, T = b15.h.values, b15.l.values, b15.index
        for k in range(w, len(b15) - w):
            t_conf = T[k + w] + pd.Timedelta(minutes=15)     # after the w-th following bar closes
            if dr == 1 and L[k] < min(np.r_[L[k - w:k], L[k + 1:k + w + 1]]): conf[t_conf] = L[k]
            if dr == -1 and H[k] > max(np.r_[H[k - w:k], H[k + 1:k + w + 1]]): conf[t_conf] = H[k]
    entry_t = ses.index[0]
    pend = sorted((t, v) for t, v in conf.items() if t > entry_t)
    pi = 0; first = True; why = 'time'
    BO, BL, AO, AH, T = ses.open.values, ses.low.values, ses.open_ask.values, ses.high_ask.values, ses.index
    x = None
    for i in range(len(ses)):
        while pi < len(pend) and pend[pi][0] <= T[i]:
            v = pend[pi][1]
            if dr == 1 and v > sl: sl = v
            if dr == -1 and v < sl: sl = v
            pi += 1
        if dr == 1:
            if not first and BO[i] <= sl: x = BO[i]; why = 'stop'; break
            if BL[i] <= sl: x = sl; why = 'stop'; break
        else:
            if not first and AO[i] >= sl: x = AO[i]; why = 'stop'; break
            if AH[i] >= sl: x = sl; why = 'stop'; break
        first = False
    if x is None:
        after = g[m >= 960]
        if len(after): x = after.open.iloc[0] if dr == 1 else after.open_ask.iloc[0]
        else: x = ses.close.iloc[-1] if dr == 1 else ses.close_ask.iloc[-1]
    if why == 'stop' and dr * (sl - (lo if dr == 1 else hi)) > 0: why = 'trail'
    return dict(dir=dr, range_hi=hi, range_lo=lo, entry=e, exit=x, risk=risk, why=why, R=dr * (x - e) / risk)


def stats(x):
    r = x.R.values
    if not len(r): return dict(n=0)
    yrs = (x.day.max() - x.day.min()).days / 365.25
    l = -r[r <= 0].sum(); e = np.cumsum(r); y = x.groupby(x.day.dt.year).R.sum()
    return dict(n=len(r), win=round((r > 0).mean() * 100, 1), PF=round(r[r > 0].sum() / l, 2), avgR=round(r.mean(), 3),
                netR=round(r.sum(), 1), R_yr=round(r.sum() / yrs, 1),
                maxDD=round(float((np.maximum.accumulate(np.r_[0, e])[1:] - e).max()), 1),
                years_pos=f'{(y > 0).sum()}/{len(y)}', best_R=round(r.max(), 1),
                pct_stop=round((x.why == 'stop').mean() * 100, 1), pct_trail=round((x.why == 'trail').mean() * 100, 1),
                pct_time=round((x.why == 'time').mean() * 100, 1), **{f'R_{k}': round(v, 1) for k, v in y.items()})


if __name__ == '__main__':
    src, out = sys.argv[1], sys.argv[2]; os.makedirs(out, exist_ok=True)
    d = pd.read_pickle(src)
    d = d[(d.high >= d.low) & (d.high_ask >= d.low_ask) & (d.open_ask >= d.open - 1e-9)]
    d.index = d.index.tz_localize('UTC').tz_convert('America/New_York').tz_localize(None)
    d = d[~d.index.duplicated()]
    d['mh'] = (d.high + d.high_ask) / 2; d['ml'] = (d.low + d.low_ask) / 2; d['mc'] = (d.close + d.close_ask) / 2
    days = [(day, g) for day, g in d.groupby(d.index.date) if pd.Timestamp(day).dayofweek < 5]
    rows, T = [], []
    for v, w in VARIANTS.items():
        tr = []
        for day, g in days:
            t = trade_day(g, w)
            if t: tr.append(dict(day=pd.Timestamp(day), variant=v, **t))
        x = pd.DataFrame(tr); T.append(x)
        for per, a, b in (('2021-2026', '2021-01-01', '2026-12-31'), ('2013-2020', '2013-01-01', '2020-12-31'),
                          ('2013-2026', '2013-01-01', '2026-12-31')):
            s = x[(x.day >= a) & (x.day <= b)]
            rows.append(dict(variant=v, period=per, **stats(s))); print({k: rows[-1].get(k) for k in
                ('variant', 'period', 'n', 'win', 'PF', 'avgR', 'R_yr', 'maxDD', 'years_pos', 'best_R', 'pct_stop', 'pct_trail', 'pct_time')}, flush=True)
    pd.DataFrame(rows).to_csv(f'{out}/summary.csv', index=False)
    pd.concat(T).to_csv(f'{out}/trades.csv.gz', index=False)
