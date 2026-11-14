"""Non-gold strategies from nas_gold_v442.mq5: NightORB, VaultBreak, IBS, RangeDE40, Range6J USDJPY.
Same tick engine as gold4 (4 ticks per bar, O-L-H-C / O-H-L-C). Times: server = New York + 7 h, CT = server - 8 h."""
import numpy as np, pandas as pd, os
import gold4 as g

SC = g.SC
SPREAD_FRAC = {'NAS': 0.00008, 'US500': 0.00011, 'DE40': 0.00008, 'USDJPY': 0.00006}


def load(name, tf):
    """name: NAS / US500 / DE40 / USDJPY ; tf: 'ts' (ts4blader M1, server time) or Dukascopy 'M15'/'M30'/'H1'."""
    p = SC + f'ac/cache/{name}_{tf}.pkl'
    if os.path.exists(p): return pd.read_pickle(p)
    if tf == 'ts':
        f = {'NAS': 'US100', 'US500': 'US500'}[name]
        d = pd.read_csv(SC + f'gdata/{f}_m1.csv', parse_dates=['Datetime']).rename(columns=str.lower).set_index('datetime')
    else:
        f = {'NAS': 'indices/nasdaq100/USATECHIDXUSD', 'US500': 'indices/s&p500/USA500IDXUSD',
             'DE40': 'indices/dax30/DEUIDXEUR', 'USDJPY': 'forex/usdjpy/USDJPY'}[name] + f'_{tf}.csv'
        d = pd.read_csv(SC + 'gdata/sg/' + f, sep='\t', header=0, names=['dt', 'open', 'high', 'low', 'close', 'volume'],
                        parse_dates=['dt']).set_index('dt')
        d.index = g.utc_to_server(d.index)
    d = d[['open', 'high', 'low', 'close', 'volume']].astype(float)
    d = d[~d.index.duplicated()].sort_index()
    d = d[(d.high >= d.low) & (d.low > 0)]
    d.to_pickle(p)
    return d


def rs(d, rule):
    return d.resample(rule, label='left', closed='left').agg({'open': 'first', 'high': 'max', 'low': 'min', 'close': 'last', 'volume': 'sum'}).dropna()


def ct_of(idx): return idx - pd.Timedelta(hours=8)


def walk_rest(e, o, h, l, c, t):
    if c >= o: e.tick(l, t, False); e.tick(h, t, False)
    else: e.tick(h, t, False); e.tick(l, t, False)
    e.tick(c, t, False)


# ---------------------------------------------------------------- session ATR (00:00-16:00 CT, Wilder 14, SMA 15)
def session_atr(path, period=14, sma=15):
    ct = ct_of(path.index); m = ct.hour * 60 + ct.minute
    x = path[(m >= 0) & (m < 960)]
    day = ct_of(x.index).normalize()
    s = x.groupby(day).agg(h=('high', 'max'), l=('low', 'min'), c=('close', 'last'))
    pc = s.c.shift(1)
    tr = np.maximum(s.h - s.l, np.maximum((s.h - pc).abs(), (pc - s.l).abs()))
    tr.iloc[0] = np.nan
    a = np.full(len(tr), np.nan); trv = tr.values
    if len(trv) > period:
        a[period] = np.nanmean(trv[1:period + 1])
        for i in range(period + 1, len(trv)): a[i] = (a[i - 1] * (period - 1) + trv[i]) / period
    v = pd.Series(a, index=s.index).rolling(sma).mean()
    return v            # value at session D; use for days AFTER D


def atr_for_day(v, day):
    k = v.index.searchsorted(day) - 1
    return v.iloc[k] if k >= 0 else np.nan


# ---------------------------------------------------------------- MT5 iADX (EMA smoothing, as ADX.mq5)
def mt5_adx(b, n=14):
    hi, lo, cl = b.high.values, b.low.values, b.close.values
    ph, pl, pc = np.roll(hi, 1), np.roll(lo, 1), np.roll(cl, 1)
    pdm = hi - ph; ndm = pl - lo
    pdm[pdm < 0] = 0; ndm[ndm < 0] = 0
    eq = pdm == ndm; pdm[eq] = 0; ndm[eq] = 0
    sm = pdm < ndm; pdm[sm] = 0; ndm[~sm & ~eq] = 0
    tr = np.maximum(hi, pc) - np.minimum(lo, pc)
    with np.errstate(divide='ignore', invalid='ignore'):
        pdi = np.where(tr != 0, 100 * pdm / tr, 0); ndi = np.where(tr != 0, 100 * ndm / tr, 0)
    pdi[0] = ndi[0] = 0
    al = 2 / (n + 1)
    P = pd.Series(pdi).ewm(alpha=al, adjust=False).mean().values
    N = pd.Series(ndi).ewm(alpha=al, adjust=False).mean().values
    with np.errstate(divide='ignore', invalid='ignore'):
        dx = np.where(P + N != 0, 100 * np.abs(P - N) / (P + N), 0)
    return pd.Series(pd.Series(dx).ewm(alpha=al, adjust=False).mean().values, index=b.index)


# ---------------------------------------------------------------- NightORB (M15 signal bars)
def run_nightorb(path, sp_frac, on_start=1380, on_end=510, or_min=15, bias=0.3333, exit_m=870, adx_min=20.0, slm=0.30, rr=3.0):
    g.SPP = sp_frac
    m15 = rs(path, '15min'); adx = mt5_adx(m15)
    atrv = session_atr(path)
    e = g.Engine('NO'); T = path.index.values; P = path[['open', 'high', 'low', 'close']].values
    ct = ct_of(path.index); CM = np.asarray(ct.hour * 60 + ct.minute); CD = ct.normalize().values
    newbar = set(np.searchsorted(T, m15.index.values).tolist())
    m15t = m15.index.values; M = m15[['open', 'high', 'low', 'close']].values; ADX = adx.values
    m15ct = ct_of(m15.index); m15cm = np.asarray(m15ct.hour * 60 + m15ct.minute); m15cd = m15ct.normalize().values
    state = dict(day=None, bias=None, orh=None, orl=None, n=0)
    k = -1
    for i in range(len(T)):
        o, h, l, c = P[i]; g.set_sp(o)
        e.tick(o, T[i], True)
        # time exit (every tick in the EA; here at each path bar open)
        for p in list(e.pos):
            if CM[i] >= exit_m or CD[i] != p['ctday']:
                e.close(p, o if p['d'] > 0 else o + g.SP, T[i], 'time')
        if i in newbar:
            k = np.searchsorted(m15t, T[i])
            if k < len(m15t) and m15t[k] == T[i] and k >= 2:
                d = m15cd[k]; mm = m15cm[k]
                if state['day'] != d: state.update(day=d, bias=None, orh=None, orl=None, n=0)
                if mm >= on_end:
                    if state['bias'] is None:
                        a = d - np.timedelta64(1440 - on_start, 'm'); b = d + np.timedelta64(on_end, 'm')
                        ctk = m15ct.values
                        lo_i, hi_i = np.searchsorted(ctk, a), np.searchsorted(ctk, b)
                        if hi_i > lo_i and hi_i < len(M) and ctk[hi_i] < b + np.timedelta64(60, 'm'):
                            rh, rl = M[lo_i:hi_i, 1].max(), M[lo_i:hi_i, 2].min(); ob = M[hi_i, 0]
                            pos = (ob - rl) / (rh - rl) if rh > rl else 0.5
                            state['bias'] = 1 if pos >= 1 - bias else (-1 if pos <= bias else 0)
                    if state['bias'] and state['orh'] is None and mm >= on_end + or_min:
                        ctk = m15ct.values; a = d + np.timedelta64(on_end, 'm'); b = d + np.timedelta64(on_end + or_min, 'm')
                        lo_i, hi_i = np.searchsorted(ctk, a), np.searchsorted(ctk, b)
                        if hi_i > lo_i: state['orh'], state['orl'] = M[lo_i:hi_i, 1].max(), M[lo_i:hi_i, 2].min()
                    if state['bias'] and state['orh'] is not None and mm < exit_m and state['n'] < 1 and not e.pos \
                            and m15cm[k - 1] >= on_end + or_min and m15cd[k - 1] == d:
                        c1 = M[k - 1, 3]
                        gl = state['bias'] > 0 and c1 > state['orh']; gs = state['bias'] < 0 and c1 < state['orl']
                        if (gl or gs) and ADX[k - 1] > adx_min:
                            atr = atr_for_day(atrv, pd.Timestamp(d))
                            if atr > 0:
                                dist = slm * atr
                                if gl: px = o + g.SP; p = e.market(1, o, px - dist, px + dist * rr, T[i])
                                else: px = o; p = e.market(-1, o, px + dist, px - dist * rr, T[i])
                                if p: p['ctday'] = d; state['n'] += 1
        walk_rest(e, o, h, l, c, T[i])
    return e.result()


# ---------------------------------------------------------------- VaultBreak (M30 signal bars, long only)
def run_vaultbreak(path, sp_frac, start=600, end=870, noise=0.30, tp_pts=40.0, sl_pts=75.0, maxt=3, pct=None):
    """pct=(tp%, sl%) scales the point stop/target to price (for old years); None = fixed points as in the EA."""
    g.SPP = sp_frac
    m30 = rs(path, '30min'); atrv = session_atr(path)
    e = g.Engine('VB'); T = path.index.values; P = path[['open', 'high', 'low', 'close']].values
    ct = ct_of(path.index); CM = np.asarray(ct.hour * 60 + ct.minute); CD = ct.normalize().values
    # running VWAP from 00:00 CT on the path bars (typical price x volume)
    tp = (path.high + path.low + path.close) / 3; vol = path.volume.where(path.volume > 0, 1.0)
    cum_pv = (tp * vol).groupby(CD).cumsum().values; cum_v = vol.groupby(CD).cumsum().values
    day_open = path.open.groupby(CD).transform('first').values
    m30t = m30.index.values; M = m30.close.values
    pos_of = {T[j]: j for j in range(len(T))}
    state = dict(day=None, n=0)
    for i in range(len(T)):
        o, h, l, c = P[i]; g.set_sp(o)
        e.tick(o, T[i], True)
        for p in list(e.pos):
            if CM[i] >= end or CD[i] != p['ctday']:
                e.close(p, o, T[i], 'time')
        k = np.searchsorted(m30t, T[i])
        if k < len(m30t) and m30t[k] == T[i] and k >= 1:
            d = CD[i]; mm = CM[i]
            if state['day'] != d: state.update(day=d, n=0)
            if start <= mm < end and state['n'] < maxt and not e.pos and CD[i - 1] == d if i > 0 else False:
                atr = atr_for_day(atrv, pd.Timestamp(d))
                if atr > 0:
                    nu = day_open[i] + noise * atr
                    c1 = M[k - 1]
                    vw = cum_pv[i - 1] / cum_v[i - 1]                 # VWAP up to the previous path bar
                    if c1 > nu and c1 > vw:
                        px = o + g.SP
                        slv, tpv = (px * pct[1] / 100, px * pct[0] / 100) if pct else (sl_pts, tp_pts)
                        p = e.market(1, o, px - slv, px + tpv, T[i])
                        if p: p['ctday'] = d; state['n'] += 1
        walk_rest(e, o, h, l, c, T[i])
    return e.result()


# ---------------------------------------------------------------- IBS (daily, decision before the US cash close)
def run_ibs(path, sp_frac, s_min=510, d_min=895, entry=0.10, exitv=0.70, max_hold=5, ma_n=200, atr_n=14, stop_atr=2.0):
    """decision at the first path bar with CT minute >= d_min (within 15 min); session HL from bars in [s_min, d_min)."""
    g.SPP = sp_frac
    d1 = rs(path, '1D')                                    # server days (NY 17:00 rollover)
    d1 = d1[d1.index.dayofweek < 5]
    sma = d1.close.rolling(ma_n).mean()
    pc = d1.close.shift(1); trr = np.maximum(d1.high, pc) - np.minimum(d1.low, pc)
    atr = trr.rolling(atr_n).mean()
    e = g.Engine('IB'); T = path.index.values; P = path[['open', 'high', 'low', 'close']].values
    ct = ct_of(path.index); CM = np.asarray(ct.hour * 60 + ct.minute); CD = ct.normalize().values; DOW = np.asarray(ct.dayofweek)
    insess = (CM >= s_min) & (CM < d_min)
    sess = pd.DataFrame({'h': path.high.values, 'l': path.low.values, 'd': CD})[insess].groupby('d').agg(h=('h', 'max'), l=('l', 'min'), n=('h', 'size'))
    srv_day = path.index.normalize().values
    d1i = d1.index.values
    done = None; hist = []
    for i in range(len(T)):
        o, h, l, c = P[i]; g.set_sp(o)
        e.tick(o, T[i], True)
        d = CD[i]
        if DOW[i] < 5 and done != d and d_min <= CM[i] <= d_min + 15 and d in sess.index:
            done = d
            hh, ll = sess.at[d, 'h'], sess.at[d, 'l']; cl = o
            hh = max(hh, cl); ll = min(ll, cl)
            if hh > ll:
                ibs = (cl - ll) / (hh - ll)
                prev = [x for x in hist[-10:] if x[0] < d]
                ph, pl = (prev[-1][1], prev[-1][2]) if prev else (None, None)
                kd = np.searchsorted(d1i, srv_day[i])                 # today's D1 bar index
                for p in list(e.pos):
                    why = None
                    if p['d'] > 0:
                        if ibs >= exitv or (ph is not None and cl > ph): why = 'ibs'
                    else:
                        if ibs <= 1 - exitv or (pl is not None and cl < pl): why = 'ibs'
                    if why is None and kd - p['d1k'] >= max_hold: why = 'hold'
                    if why: e.close(p, o if p['d'] > 0 else o + g.SP, T[i], why)
                if not e.pos and kd >= 1:
                    ma = sma.iloc[kd - 1]; a = atr.iloc[kd - 1]
                    ls = ibs <= entry; ss = ibs >= 1 - entry
                    if (ls and cl > ma) or (ss and cl < ma):
                        if a > 0 and not np.isnan(ma):
                            if ls: px = o + g.SP; p = e.market(1, o, px - stop_atr * a, 0, T[i])
                            else: px = o; p = e.market(-1, o, px + stop_atr * a, 0, T[i])
                            if p: p['d1k'] = kd
                hist.append((d, sess.at[d, 'h'], sess.at[d, 'l']))
        walk_rest(e, o, h, l, c, T[i])
    return e.result()


# ---------------------------------------------------------------- RangeDE40 (server-time range, stops at the sides)
def run_rangede40(path, sp_frac, r_start=480, r_end=660, close_m=1080, step=5):
    g.SPP = sp_frac
    e = g.Engine('RB'); T = path.index.values; P = path[['open', 'high', 'low', 'close']].values
    SM = np.asarray(path.index.hour * 60 + path.index.minute); SD = path.index.normalize().values; DOW = np.asarray(path.index.dayofweek)
    inr = (SM >= r_start) & (SM < r_end)
    gr = pd.DataFrame({'h': path.high.values, 'l': path.low.values, 'd': SD})[inr].groupby('d').agg(h=('h', 'max'), l=('l', 'min'), n=('h', 'size'))
    need = max(6, (r_end - r_start) // 10) * 5 // step
    gr = gr[gr.n >= need]
    placed = closed = None
    for i in range(len(T)):
        o, h, l, c = P[i]; g.set_sp(o); d = SD[i]; m = SM[i]
        e.tick(o, T[i], True)
        if DOW[i] < 5:
            if m >= close_m and closed != d:
                closed = d; e.pend = []
                for p in list(e.pos): e.close(p, o if p['d'] > 0 else o + g.SP, T[i], 'time')
            if m >= r_end and placed != d and closed != d:
                placed = d
                if d in gr.index:
                    hi, lo = gr.at[d, 'h'], gr.at[d, 'l']
                    if hi > lo:
                        up = o + g.SP >= hi; dn = o <= lo
                        if not (up and dn):
                            if up: e.market(1, o, lo, 0, T[i])
                            else: e.stop_order(1, hi, lo, 0, T[i], oco=d)
                            if dn: e.market(-1, o, hi, 0, T[i])
                            elif not up: e.stop_order(-1, lo, hi, 0, T[i], oco=d)
                            if (up or dn) and len(e.pos):         # [fix 2026-11-15] the EA's OCO also fires on a MARKET fill
                                e.pend = [x for x in e.pend if x['oco'] != d]
        walk_rest(e, o, h, l, c, T[i])
    return e.result()
