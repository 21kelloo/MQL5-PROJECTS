"""SAPSAN strategies on genuine Dukascopy BID + ASK data.

Reuses the validated tick engines (gold4.py / others.py: SmashDay, GoldSpring, Range6J, Donchian, NightORB, VaultBreak,
IBS, RangeDE40) and adds ATRCandle and NasMom. What changes versus the earlier single-price runs:
  * every path bar carries real bid OHLC and real ask OHLC (Dukascopy M1, or H1 for the long-history check);
  * each of the four ticks of a bar (O, L/H, H/L, C) uses the spread measured at that point, so the ask path is the
    real ask OHLC: longs enter at the ask and exit at the bid, shorts enter at the bid and exit at the ask, long stops
    trigger on the bid, short stops on the ask;
  * commission is in price units per round trip (COMM), converted to R per trade; overnight financing is charged at
    SWAP_FRAC of the entry price per night held (both directions).
Clock: Dukascopy UTC -> broker server time = New York + 7 h (same as Vantage), CT = server - 8 h."""
import numpy as np, pandas as pd
import gold4 as g, others as O

DUKA = '/home/claude/fxresearch/duka/'
COMM = {'XAUUSD': 0.07, 'US100': 0.0, 'US500': 0.0, 'GER40': 0.0, 'USDJPY': 0.007}   # price units, round trip
SWAP_FRAC = 0.00008                                                                # 0.008 % of price per night
MKT = None                                                                         # market of the current run

# ----------------------------------------------------------------------------- data
def load(sym, tf='M1'):
    d = pd.read_pickle(f'{DUKA}{sym}_{tf}_bidask.pkl')
    d = d[~d.index.duplicated()].sort_index()
    d.index = g.utc_to_server(d.index)
    d = d[~d.index.duplicated()]
    ok = (d.high >= d.low) & (d.high_ask >= d.low_ask) & (d.low > 0) & (d.open_ask >= d.open - 1e-9)
    return d[ok]


def resample(d, rule):
    return d.resample(rule, label='left', closed='left').agg({'open': 'first', 'high': 'max', 'low': 'min', 'close': 'last'}).dropna()


# ----------------------------------------------------------------------------- per-tick spread hook
_CTX = {}


def prepare(path):
    """Register the bid/ask path that the next run_* call will walk. Returns the bid-only frame to pass to it."""
    B = path[['open', 'high', 'low', 'close']].values
    A = path[['open_ask', 'high_ask', 'low_ask', 'close_ask']].values
    _CTX.update(B=B, S=np.maximum(A - B, 0.0), i=-1, cur={})
    return path[['open', 'high', 'low', 'close', 'volume']]


def _set_sp(px):
    i = _CTX['i'] = _CTX['i'] + 1
    b = _CTX['B'][i]; s = _CTX['S'][i]
    assert abs(px - b[0]) < 1e-9, f'path misaligned at bar {i}: {px} vs {b[0]}'
    cur = {}
    for k in range(4):                         # price -> spread at that point (ties: keep the wider spread)
        cur[b[k]] = max(cur.get(b[k], 0.0), s[k])
    _CTX['cur'] = cur
    g.SP = s[0]


_tick0 = g.Engine.tick


def _tick(self, bid, t, first):
    sp = _CTX['cur'].get(bid)
    if sp is not None: g.SP = sp
    return _tick0(self, bid, t, first)


def _close(self, p, px, t, why):
    nights = max(0, (pd.Timestamp(t).normalize() - pd.Timestamp(p['t']).normalize()).days)
    cost = COMM.get(MKT, 0.0) + SWAP_FRAC * p['e'] * nights
    R = (px - p['e']) * p['d'] / p['risk'] - cost / p['risk']
    self.trades.append((p['t'], t, p['d'], p['e'], R, why, p['risk'], nights)); self.pos.remove(p)


def _result(self):
    return pd.DataFrame(self.trades, columns=['open', 'close', 'dir', 'entry', 'R', 'why', 'risk', 'nights'])


g.set_sp = _set_sp; g.Engine.tick = _tick; g.Engine.close = _close; g.Engine.result = _result; g.COMM_R = 0.0


def check_done():
    assert _CTX['i'] == len(_CTX['B']) - 1, f"walked {_CTX['i'] + 1} of {len(_CTX['B'])} bars"


# ----------------------------------------------------------------------------- wrappers for the engine strategies
def run(tag, path, sym, **kw):
    global MKT
    MKT = sym
    bid = prepare(path)
    P4 = bid[['open', 'high', 'low', 'close']]
    if tag == 'SD':   r = g.run_smashday(P4, resample(P4, '4h'))
    elif tag == 'GS': r = g.run_goldspring(P4, resample(P4, '4h'))
    elif tag == 'DC': r = g.run_donchian(P4, resample(P4, '1h'))
    elif tag in ('RG', 'RJ'):
        r = g.run_range6j(P4, rs=kw.get('rs', 100), re_=kw.get('re_', 400), close_min=kw.get('close_min', 1140),
                          fri_close=kw.get('fri_close', 1135), rng_step=kw.get('rng_step', 1))
    elif tag == 'NO': r = O.run_nightorb(bid, 0)
    elif tag == 'VB': r = O.run_vaultbreak(bid, 0)
    elif tag == 'IB': r = O.run_ibs(bid, 0)
    elif tag == 'RB': r = O.run_rangede40(bid, 0, step=kw.get('step', 1))
    else: raise ValueError(tag)
    check_done()
    return r


# ----------------------------------------------------------------------------- ATRCandle (XAUUSD H1), bid/ask
def run_atrcandle(path, sym='XAUUSD', atr_n=200, mult=2.5, zone=25.0, sl_pct=0.5, tp_pct=3.5, max_open=3):
    """H1 candle range > mult x ATR(atr_n) (MT5 iATR = SMA of TR) and close in the outer zone% -> market order at the
    next bar open (long at ask, short at bid); SL/TP as % of the signal candle close; max_open trades at once.
    Exits walked on the path bars: long SL/TP on the bid, short SL/TP on the ask; stop first if both in one bar."""
    b = path; h1 = resample(b[['open', 'high', 'low', 'close']], '1h')
    pc = h1.close.shift(1)
    tr = np.maximum(h1.high, pc) - np.minimum(h1.low, pc); tr.iloc[0] = h1.high.iloc[0] - h1.low.iloc[0]
    atr = tr.rolling(atr_n).mean()
    rng = h1.high - h1.low; pos = (h1.close - h1.low) / rng
    ok = (rng > mult * atr) & atr.notna() & (rng > 0)
    sig = pd.DataFrame({'dir': np.where(ok & (pos >= 1 - zone / 100), 1, np.where(ok & (pos <= zone / 100), -1, 0)),
                        'cl': h1.close.values}, index=h1.index)
    sig = sig[sig.dir != 0]; sig['t'] = sig.index + pd.Timedelta(hours=1)
    T = b.index.values
    BO, BH, BL, BC = (b[c].values for c in ('open', 'high', 'low', 'close'))
    AO, AH, AL, AC = (b[c].values for c in ('open_ask', 'high_ask', 'low_ask', 'close_ask'))
    out = []; open_until = []
    for t_sig, d, cl in zip(sig.t.values, sig.dir.values, sig.cl.values):
        open_until = [x for x in open_until if x > t_sig]
        if max_open and len(open_until) >= max_open: continue
        i = np.searchsorted(T, t_sig)
        if i >= len(T) or (T[i] - t_sig) > np.timedelta64(3, 'D'): continue
        entry = AO[i] if d > 0 else BO[i]
        sl = cl * (1 - d * sl_pct / 100); tp = cl * (1 + d * tp_pct / 100)
        risk = (entry - sl) * d
        if risk <= 0: continue
        j = min(len(T), i + 400000)
        if d > 0: adv, fav, op = BL[i:j], BH[i:j], BO[i:j]
        else:     adv, fav, op = -AH[i:j], -AL[i:j], -AO[i:j]
        s_, t_ = sl * d, tp * d
        hs = adv <= s_; ht = fav >= t_
        ks = int(np.argmax(hs)) if hs.any() else 10 ** 9; kt = int(np.argmax(ht)) if ht.any() else 10 ** 9
        if ks == 10 ** 9 and kt == 10 ** 9: continue                  # still open at the end of the data
        if ks <= kt: k = ks; px = min(s_, op[k]) if k > 0 else min(s_, op[k]); why = 'sl'
        else: k = kt; px = max(t_, op[k]) if k > 0 else t_; why = 'tp'
        px *= d; tx = T[i + k]
        nights = max(0, (pd.Timestamp(tx).normalize() - pd.Timestamp(T[i]).normalize()).days)
        R = (px - entry) * d / risk - (COMM.get(sym, 0) + SWAP_FRAC * entry * nights) / risk
        open_until.append(tx)
        out.append((pd.Timestamp(T[i]), pd.Timestamp(tx), d, entry, R, why, risk, nights))
    return pd.DataFrame(out, columns=['open', 'close', 'dir', 'entry', 'R', 'why', 'risk', 'nights'])


# ----------------------------------------------------------------------------- NasMom (US100 M5), bid/ask
def run_nasmom(path, sym='US100', open_ct=510, ema_n=12, stop_pct=0.6, trail_start_r=0.5, atr_n=14, trail_atr=6.0,
               lock_r=0.0, window=10, one_position=False):
    """Port of SAPSAN CNasMom (long only, PROFIT_ONLY trail):
    entry: first M1 bar at/after 08:35 CT (within `window` min): if the closed 08:30-CT M5 candle closed above
    EMA(ema_n) of M5 closes -> buy at the ask, stop = entry x (1 - stop_pct %), no target; one entry per CT day.
    trail: at the first tick of each new M5 bar, best = highest bid high of the M5 bars since entry (incl. the last
    closed one); once best - entry >= trail_start_r x R, candidate = best - trail_atr x ATR(atr_n, M5, SMA of TR) of
    the last closed bar; it is used only if it is at/above entry + lock_r x R and above the current stop.
    The stop is checked on the bid of every M1 bar (gap through the stop = fill at the bar open)."""
    b = path
    m5 = resample(b[['open', 'high', 'low', 'close']], '5min')
    ema = m5.close.ewm(span=ema_n, adjust=False).mean()
    pc = m5.close.shift(1)
    atr = (np.maximum(m5.high, pc) - np.minimum(m5.low, pc)).rolling(atr_n).mean()
    m5t = m5.index.values; M5H = m5.high.values; M5C = m5.close.values; EMA = ema.values; ATR = atr.values
    T = b.index.values
    BO, BL = b.open.values, b.low.values; AO = b.open_ask.values
    bucket = b.index.floor('5min').values
    ct = b.index - pd.Timedelta(hours=8)
    CTM = np.asarray(ct.hour * 60 + ct.minute); CTD = ct.normalize().values; DOW = np.asarray(ct.dayofweek)
    m5_idx = {t: k for k, t in enumerate(m5t)}
    pos = []; out = []; done_day = None; sig = open_ct + 5
    for i in range(len(T)):
        t = T[i]
        # ---- Manage: first tick of a new M5 bar
        if i > 0 and bucket[i] != bucket[i - 1] and pos:
            k1 = np.searchsorted(m5t, bucket[i]) - 1                 # last closed M5 bar
            if k1 >= 0 and not np.isnan(ATR[k1]):
                for p in pos:
                    kk = p['k0']
                    if k1 >= kk: p['best'] = max(p['best'], M5H[kk:k1 + 1].max()); p['k0'] = k1 + 1
                    R = p['e'] * stop_pct / 100
                    if p['best'] - p['e'] < trail_start_r * R: continue
                    cand = p['best'] - trail_atr * ATR[k1]
                    if cand < p['e'] + lock_r * R: continue
                    if cand > p['sl'] and cand < BO[i]: p['sl'] = cand
        # ---- Process: entry window
        d = CTD[i]
        if DOW[i] < 5 and done_day != d and CTM[i] >= sig:
            if CTM[i] > sig + window: done_day = d
            else:
                done_day = d
                bar = d + np.timedelta64(8, 'h') + np.timedelta64(open_ct, 'm')     # 08:30 CT in server time
                k = m5_idx.get(bar)
                opened_today = any(p['ctd'] == d for p in pos)
                if k is not None and M5C[k] > EMA[k] and not opened_today and not (one_position and pos):
                    e = AO[i]; sl = e * (1 - stop_pct / 100)
                    pos.append(dict(e=e, sl=sl, risk=e - sl, best=e, t=t, ctd=d, k0=np.searchsorted(m5t, bucket[i])))
        # ---- stops on this M1 bar (bid)
        for p in list(pos):
            px = None
            if BO[i] <= p['sl'] and p['t'] != t: px = BO[i]
            elif BL[i] <= p['sl']: px = p['sl']
            if px is not None:
                nights = max(0, (pd.Timestamp(t).normalize() - pd.Timestamp(p['t']).normalize()).days)
                R = (px - p['e']) / p['risk'] - (COMM.get(sym, 0) + SWAP_FRAC * p['e'] * nights) / p['risk']
                out.append((pd.Timestamp(p['t']), pd.Timestamp(t), 1, p['e'], R, 'sl' if px <= p['e'] else 'trail', p['risk'], nights))
                pos.remove(p)
    return pd.DataFrame(out, columns=['open', 'close', 'dir', 'entry', 'R', 'why', 'risk', 'nights'])


# ----------------------------------------------------------------------------- stats
def stats(df, start=None, end=None):
    if start: df = df[df.open >= start]
    if end: df = df[df.open < end]
    if len(df) < 5: return dict(n=len(df))
    R = df.R.values; w = R > 0
    eq = np.cumsum(R); dd = eq - np.maximum.accumulate(np.concatenate(([0], eq)))[1:]
    gl = -R[~w].sum(); yrs = max((pd.Timestamp(df.close.max()) - pd.Timestamp(df.open.min())).days / 365.25, 0.1)
    return dict(n=len(R), win=round(w.mean() * 100, 1), netR=round(R.sum(), 1), R_yr=round(R.sum() / yrs, 1),
                PF=round(R[w].sum() / gl, 2) if gl > 0 else np.inf, avgR=round(R.mean(), 3),
                maxDD=round(-dd.min(), 1), ret_dd=round(R.sum() / max(-dd.min(), 1e-9), 2))
