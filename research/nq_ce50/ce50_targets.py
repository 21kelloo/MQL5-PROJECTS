"""CE 50 % model follow-up: fixed R targets and a +1R breakeven stop (rules: SPEC_targets.md, fixed before running).
Usage: python3 ce50_targets.py PATH_TO_US100_M1_bidask.pkl OUTDIR"""
import os, sys, numpy as np, pandas as pd

TARGETS = [None, 1.0, 1.5, 2.0, 3.0, 5.0]
BES = [False, True]
W = 1


def prep_day(g):
    """Everything the MAIN rules fix for the day: direction, entry, stop, swing schedule, session bars."""
    m = g.index.hour * 60 + g.index.minute
    rng = g[(m >= 510) & (m < 570)]; sigb = g[(m >= 570) & (m < 573)]
    if len(rng) < 50 or len(sigb) < 3: return None
    hi, lo = rng.mh.max(), rng.ml.min(); mid = (hi + lo) / 2; c = sigb.mc.iloc[-1]
    if c == mid: return None
    dr = 1 if c > mid else -1
    ses = g[(m >= 573) & (m < 960)]
    if len(ses) == 0 or (ses.index[0].hour * 60 + ses.index[0].minute) != 573: return None
    e = ses.open_ask.iloc[0] if dr == 1 else ses.open.iloc[0]
    sl0 = lo if dr == 1 else hi; risk = dr * (e - sl0)
    if risk <= 0: return None
    q = g[(m >= 510) & (m < 960)]
    b15 = q.groupby(q.index.floor('15min')).agg(h=('mh', 'max'), l=('ml', 'min'))
    H, L, T = b15.h.values, b15.l.values, b15.index
    sw = []
    for k in range(W, len(b15) - W):
        tc = T[k + W] + pd.Timedelta(minutes=15)
        if tc <= ses.index[0]: continue
        if dr == 1 and L[k] < min(np.r_[L[k - W:k], L[k + 1:k + W + 1]]): sw.append((tc, L[k]))
        if dr == -1 and H[k] > max(np.r_[H[k - W:k], H[k + 1:k + W + 1]]): sw.append((tc, H[k]))
    sw.sort()
    after = g[m >= 960]
    if len(after): xc = after.open.iloc[0] if dr == 1 else after.open_ask.iloc[0]
    else: xc = ses.close.iloc[-1] if dr == 1 else ses.close_ask.iloc[-1]
    return dict(dr=dr, e=e, sl0=sl0, risk=risk, sw=sw, T=ses.index, BO=ses.open.values, BH=ses.high.values,
                BL=ses.low.values, AO=ses.open_ask.values, AH=ses.high_ask.values, AL=ses.low_ask.values, xc=xc)


def simulate(D, tp, be):
    dr, e, sl, risk = D['dr'], D['e'], D['sl0'], D['risk']
    T, sw = D['T'], D['sw']; pi = 0; mfe = 0.0; be_armed = False
    tgt = e + dr * tp * risk if tp else None
    for i in range(len(T)):
        while pi < len(sw) and sw[pi][0] <= T[i]:
            v = sw[pi][1]
            if dr * (v - sl) > 0: sl = v
            pi += 1
        if be_armed and dr * (e - sl) > 0: sl = e
        if dr == 1:
            if i > 0 and D['BO'][i] <= sl: return (D['BO'][i] - e) / risk, mfe, 'stop'
            if D['BL'][i] <= sl: return (sl - e) / risk, mfe, 'stop'
            if tgt is not None and D['BH'][i] >= tgt: return tp, max(mfe, tp), 'target'
            mfe = max(mfe, (D['BH'][i] - e) / risk)
        else:
            if i > 0 and D['AO'][i] >= sl: return (e - D['AO'][i]) / risk, mfe, 'stop'
            if D['AH'][i] >= sl: return (e - sl) / risk, mfe, 'stop'
            if tgt is not None and D['AL'][i] <= tgt: return tp, max(mfe, tp), 'target'
            mfe = max(mfe, (e - D['AL'][i]) / risk)
        if be and mfe >= 1.0: be_armed = True
    return dr * (D['xc'] - e) / risk, mfe, 'time'


def stats(x):
    r = x.R.values; l = -r[r <= 0].sum(); e = np.cumsum(r)
    yrs = (x.day.max() - x.day.min()).days / 365.25
    return dict(n=len(r), win=round((r > 0).mean() * 100, 1), PF=round(r[r > 0].sum() / l, 3), avgR=round(r.mean(), 3),
                netR=round(r.sum(), 1), R_yr=round(r.sum() / yrs, 1),
                maxDD=round(float((np.maximum.accumulate(np.r_[0, e])[1:] - e).max()), 1),
                pct_target=round((x.why == 'target').mean() * 100, 1))


if __name__ == '__main__':
    src, out = sys.argv[1], sys.argv[2]; os.makedirs(out, exist_ok=True)
    d = pd.read_pickle(src)
    d = d[(d.high >= d.low) & (d.high_ask >= d.low_ask) & (d.open_ask >= d.open - 1e-9)]
    d.index = d.index.tz_localize('UTC').tz_convert('America/New_York').tz_localize(None)
    d = d[~d.index.duplicated()]
    d['mh'] = (d.high + d.high_ask) / 2; d['ml'] = (d.low + d.low_ask) / 2; d['mc'] = (d.close + d.close_ask) / 2
    DAYS = [(pd.Timestamp(day), D) for day, g in d.groupby(d.index.date)
            if pd.Timestamp(day).dayofweek < 5 and (D := prep_day(g)) is not None]
    print('trading days', len(DAYS), flush=True)
    rows, T = [], []
    for tp in TARGETS:
        for be in BES:
            tr = []
            for day, D in DAYS:
                R, mfe, why = simulate(D, tp, be)
                tr.append(dict(day=day, dir=D['dr'], R=R, mfe=mfe, why=why))
            x = pd.DataFrame(tr); name = f"TP {tp if tp else 'none'} | BE {'on' if be else 'off'}"
            x['variant'] = name; T.append(x)
            for per, a, b in (('2021-2026', '2021-01-01', '2026-12-31'), ('2013-2020', '2013-01-01', '2020-12-31')):
                rows.append(dict(variant=name, period=per, **stats(x[(x.day >= a) & (x.day <= b)])))
                print(rows[-1], flush=True)
    S = pd.DataFrame(rows); S.to_csv(f'{out}/targets_summary.csv', index=False)
    A = pd.concat(T); A.to_csv(f'{out}/targets_trades.csv.gz', index=False)
    base = A[A.variant == 'TP none | BE off']
    lost = base[base.R <= 0]
    print('MFE of losing MAIN trades: reached +0.5R %.0f%%, +1R %.0f%%, +2R %.0f%% (n=%d)' %
          ((lost.mfe >= 0.5).mean() * 100, (lost.mfe >= 1).mean() * 100, (lost.mfe >= 2).mean() * 100, len(lost)))
    print('MFE of all MAIN trades: reached +1R %.0f%%, +2R %.0f%%, +3R %.0f%%, +5R %.0f%%' %
          tuple((base.mfe >= k).mean() * 100 for k in (1, 2, 3, 5)))
