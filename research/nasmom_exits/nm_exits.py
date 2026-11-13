"""Nas momentum (SAPSAN NM) with its current exits vs the CE50 exits, long-only vs long+short.
Rules: SPEC.md (fixed before running). Data: Dukascopy US100 M1 BID+ASK in server time (New York + 7 h).
Usage: python3 nm_exits.py PATH_TO_US100_M1_bidask.pkl OUTDIR"""
import os, sys, numpy as np, pandas as pd
from numba import njit

STOP_PCT, TRAIL_START_R, ATR_N, TRAIL_ATR, EMA_N, WINDOW = 0.6, 0.5, 14, 6.0, 12, 10
SWAP = 0.00008
SRV_RANGE0, SRV_SIG, SRV_EXIT = 15 * 60 + 30, 16 * 60 + 35, 23 * 60      # 08:30, 09:35, 16:00 New York in server minutes


def load(src):
    d = pd.read_pickle(src)
    d = d[~d.index.duplicated()].sort_index()
    d.index = d.index.tz_localize('UTC').tz_convert('America/New_York').tz_localize(None) + pd.Timedelta(hours=7)
    d = d[~d.index.duplicated()]
    ok = (d.high >= d.low) & (d.high_ask >= d.low_ask) & (d.low > 0) & (d.open_ask >= d.open - 1e-9)
    return d[ok]


@njit(cache=True)
def sim_current(i0, dr, e, BO, BL, AO, AH, m5k, M5H, M5L, ATR, day):
    """Original NM exit for one trade. Returns (exit index, exit price, why 1=stop 2=trail)."""
    n = len(BO); risk = e * STOP_PCT / 100.0
    sl = e - risk if dr == 1 else e + risk
    best = e; k0 = m5k[i0]
    for i in range(i0, n):
        if i > i0 and m5k[i] != m5k[i - 1]:
            k1 = m5k[i] - 1
            if k1 >= k0 and not np.isnan(ATR[k1]):
                if dr == 1:
                    for kk in range(k0, k1 + 1): best = max(best, M5H[kk])
                else:
                    for kk in range(k0, k1 + 1): best = min(best, M5L[kk])
                k0 = k1 + 1
                if dr * (best - e) >= TRAIL_START_R * risk:
                    cand = best - dr * TRAIL_ATR * ATR[k1]
                    if dr == 1:
                        if cand >= e and cand > sl and cand < BO[i]: sl = cand
                    else:
                        if cand <= e and cand < sl and cand > AO[i]: sl = cand
        if dr == 1:
            if i > i0 and BO[i] <= sl: return i, BO[i], (1 if BO[i] <= e else 2)
            if BL[i] <= sl: return i, sl, (1 if sl <= e else 2)
        else:
            if i > i0 and AO[i] >= sl: return i, AO[i], (1 if AO[i] >= e else 2)
            if AH[i] >= sl: return i, sl, (1 if sl >= e else 2)
    return n - 1, (BO[n - 1] if dr == 1 else AO[n - 1]), 3


def sim_ce50(i0, dr, e, d, sw, plus):
    """CE50 exits for one trade: M15 swing trail, exit 16:00 NY; plus = breakeven at +1R and 5R target."""
    risk = e * STOP_PCT / 100.0; sl = e - dr * risk
    T, BO, BH, BL, AO, AH, AL, M = d['T'], d['BO'], d['BH'], d['BL'], d['AO'], d['AH'], d['AL'], d['MIN']
    day = d['DAY'][i0]; tgt = e + dr * 5.0 * risk if plus else None
    pi = 0; mfe = 0.0; be = False; i = i0
    while i < len(T) and d['DAY'][i] == day:
        if i > i0 and M[i] >= SRV_EXIT:
            return i, (BO[i] if dr == 1 else AO[i]), 'time'
        while pi < len(sw) and sw[pi][0] <= T[i]:
            v = sw[pi][1]
            if dr * (v - sl) > 0: sl = v
            pi += 1
        if be and dr * (e - sl) > 0: sl = e
        if dr == 1:
            if i > i0 and BO[i] <= sl: return i, BO[i], 'stop'
            if BL[i] <= sl: return i, sl, 'stop'
            if tgt is not None and BH[i] >= tgt: return i, tgt, 'target'
            mfe = max(mfe, (BH[i] - e) / risk)
        else:
            if i > i0 and AO[i] >= sl: return i, AO[i], 'stop'
            if AH[i] >= sl: return i, sl, 'stop'
            if tgt is not None and AL[i] <= tgt: return i, tgt, 'target'
            mfe = max(mfe, (e - AL[i]) / risk)
        if plus and mfe >= 1.0: be = True
        i += 1
    i -= 1
    return i, (d['BC'][i] if dr == 1 else d['AC'][i]), 'time'


def stats(x):
    r = x.R.values
    if len(r) == 0: return dict(n=0)
    l = -r[r <= 0].sum(); e = np.cumsum(r); yrs = (x.close.max() - x.open.min()).days / 365.25
    return dict(n=len(r), win=round((r > 0).mean() * 100, 1), PF=round(r[r > 0].sum() / l, 2), avgR=round(r.mean(), 3),
                netR=round(r.sum(), 1), R_yr=round(r.sum() / yrs, 1),
                maxDD=round(float((np.maximum.accumulate(np.r_[0, e])[1:] - e).max()), 1),
                med_hold_h=round(float(((x.close - x.open).dt.total_seconds() / 3600).median()), 1))


if __name__ == '__main__':
    src, out = sys.argv[1], sys.argv[2]; os.makedirs(out, exist_ok=True)
    b = load(src)
    m5 = b[['open', 'high', 'low', 'close']].resample('5min', label='left', closed='left').agg(
        {'open': 'first', 'high': 'max', 'low': 'min', 'close': 'last'}).dropna()
    ema = m5.close.ewm(span=EMA_N, adjust=False).mean()
    pc = m5.close.shift(1)
    atr = (np.maximum(m5.high, pc) - np.minimum(m5.low, pc)).rolling(ATR_N).mean()
    m5t = m5.index.values
    m5k = np.searchsorted(m5t, b.index.floor('5min').values).astype(np.int64)
    d = dict(T=b.index.values, BO=b.open.values, BH=b.high.values, BL=b.low.values, BC=b.close.values,
             AO=b.open_ask.values, AH=b.high_ask.values, AL=b.low_ask.values, AC=b.close_ask.values,
             MIN=np.asarray(b.index.hour * 60 + b.index.minute), DAY=b.index.normalize().values)
    dayint = d['DAY'].astype('datetime64[D]').astype(np.int64)
    # M15 bid bars for swings
    m15 = b[['high', 'low']].resample('15min', label='left', closed='left').agg({'high': 'max', 'low': 'min'}).dropna()
    # ---- signals: one per server day
    sig = []
    m5_pos = {t: k for k, t in enumerate(m5t)}
    for day in pd.unique(d['DAY']):
        dts = pd.Timestamp(day)
        if dts.dayofweek >= 5 or dts < pd.Timestamp('2013-10-01'): continue
        k = m5_pos.get(np.datetime64(dts + pd.Timedelta(minutes=SRV_SIG - 5)))
        if k is None: continue
        c, em = m5.close.iloc[k], ema.iloc[k]
        if c == em: continue
        dr = 1 if c > em else -1
        lo = np.searchsorted(d['T'], np.datetime64(dts + pd.Timedelta(minutes=SRV_SIG)))
        if lo >= len(d['T']) or d['DAY'][lo] != day or d['MIN'][lo] > SRV_SIG + WINDOW: continue
        sig.append((dts, lo, dr))
    print('signal days', len(sig), flush=True)
    rows, T = [], []
    for exits in ('CURRENT', 'CE50', 'CE50+'):
        tr = []
        for dts, i0, dr in sig:
            e = d['AO'][i0] if dr == 1 else d['BO'][i0]
            if exits == 'CURRENT':
                xi, xp, w = sim_current(i0, dr, e, d['BO'], d['BL'], d['AO'], d['AH'], m5k, m5.high.values,
                                        m5.low.values, atr.values, dayint)
                why = {1: 'stop', 2: 'trail', 3: 'open'}[w]
            else:
                q = m15[(m15.index >= dts + pd.Timedelta(minutes=SRV_RANGE0)) & (m15.index < dts + pd.Timedelta(minutes=SRV_EXIT))]
                H, L, TT = q.high.values, q.low.values, q.index
                sw = []
                for k in range(1, len(q) - 1):
                    tc = TT[k + 1] + pd.Timedelta(minutes=15)
                    if tc <= pd.Timestamp(d['T'][i0]): continue
                    if dr == 1 and L[k] < L[k - 1] and L[k] < L[k + 1]: sw.append((np.datetime64(tc), L[k]))
                    if dr == -1 and H[k] > H[k - 1] and H[k] > H[k + 1]: sw.append((np.datetime64(tc), H[k]))
                sw.sort()
                xi, xp, why = sim_ce50(i0, dr, e, d, sw, exits == 'CE50+')
            risk = e * STOP_PCT / 100.0
            t0, t1 = pd.Timestamp(d['T'][i0]), pd.Timestamp(d['T'][xi])
            nights = max(0, (t1.normalize() - t0.normalize()).days)
            R = dr * (xp - e) / risk - SWAP * e * nights / risk
            tr.append(dict(open=t0, close=t1, dir=dr, entry=e, exit=xp, R=R, why=why, nights=nights))
        x = pd.DataFrame(tr); x['exits'] = exits; T.append(x)
        for dirs, dsel in (('long only', [1]), ('long+short', [1, -1]), ('short only', [-1])):
            for per, a, bb in (('2013-10..2020', '2013-10-01', '2021-01-01'), ('2021..2026-10', '2021-01-01', '2027-01-01')):
                s = x[x.dir.isin(dsel) & (x.open >= a) & (x.open < bb)]
                y = s.groupby(s.close.dt.year).R.sum()
                rows.append(dict(exits=exits, dirs=dirs, period=per, **stats(s), years_pos=f'{(y > 0).sum()}/{len(y)}'))
                print(rows[-1], flush=True)
    pd.DataFrame(rows).to_csv(f'{out}/summary.csv', index=False)
    pd.concat(T).to_csv(f'{out}/trades.csv.gz', index=False)
