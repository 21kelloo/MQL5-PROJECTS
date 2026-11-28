"""SAPSAN intraday strategies on CME futures - exactly SPEC.md.
Engine: one-minute bars. Each strategy returns a DataFrame of trades with entry/exit and P&L in points."""
import math, numpy as np, pandas as pd

FX = '/home/claude/fxresearch/'
COMM = 2.0                                   # $ per micro contract round turn


# ------------------------------------------------------------------ instruments
class Inst:
    """Arrays for one instrument. For MNQ bid == ask == trade prices (spread covered by the 1-tick slippage)."""
    def __init__(self, df, tick, ppt, has_ba):
        self.n = len(df); self.tick = tick; self.ppt = ppt          # ppt = $ per point per micro contract
        idx = df.index.tz_localize('UTC') if df.index.tz is None else df.index
        self.utc = idx
        ct = idx.tz_convert('America/Chicago').tz_localize(None); ny = idx.tz_convert('America/New_York').tz_localize(None)
        self.ct = ct.values; self.ct_day = ct.normalize().values; self.ct_min = (ct.hour * 60 + ct.minute).values
        self.ct_dow = ct.dayofweek.values
        srv = ny + pd.Timedelta(hours=7)
        self.srv_day = srv.normalize().values; self.srv_min = (srv.hour * 60 + srv.minute).values; self.srv_dow = srv.dayofweek.values
        self.bo, self.bh, self.bl, self.bc = (df[c].values.astype(float) for c in ('open', 'high', 'low', 'close'))
        if has_ba:
            self.ao, self.ah, self.al, self.ac = (df[c].values.astype(float) for c in ('open_ask', 'high_ask', 'low_ask', 'close_ask'))
        else:
            self.ao, self.ah, self.al, self.ac = self.bo, self.bh, self.bl, self.bc
        self.vol = df['volume'].values.astype(float)
        self.ns = idx.values.astype('datetime64[ns]').astype(np.int64)   # utc ns for searching

    def first_at_or_after(self, ns):
        return int(np.searchsorted(self.ns, ns, side='left'))


def load_mnq():
    d = pd.read_pickle(FX + 'mnq/MNQ_1m.pkl')
    return Inst(d, 0.25, 2.0, False)


def load_gold():
    a = pd.read_pickle(FX + 'gc/GC_M1_bidask.pkl'); b = pd.read_pickle(FX + 'mgc/MGC_M1_bidask.pkl')
    d = pd.concat([a[a.index < '2020-01-01'], b[b.index >= '2020-01-01']]).sort_index()
    d = d[~d.index.duplicated()]
    return Inst(d, 0.10, 10.0, True)


def ct_ns(day, minute):
    """UTC ns of CT wall time day (np.datetime64 date) + minute."""
    t = pd.Timestamp(day) + pd.Timedelta(minutes=int(minute))
    return pd.Timestamp(t).tz_localize('America/Chicago', ambiguous=False, nonexistent='shift_forward').tz_convert('UTC').value


def srv_ns(day, minute):
    t = pd.Timestamp(day) + pd.Timedelta(minutes=int(minute)) - pd.Timedelta(hours=7)
    return pd.Timestamp(t).tz_localize('America/New_York', ambiguous=False, nonexistent='shift_forward').tz_convert('UTC').value


# ------------------------------------------------------------------ fills
def entry_market(I, i, d):
    """Market entry at the open of minute i (+1 tick slippage)."""
    return (I.ao[i] + I.tick) if d == 1 else (I.bo[i] - I.tick)


def exit_market(I, i, d, at='open'):
    if at == 'open': return (I.bo[i] - I.tick) if d == 1 else (I.ao[i] + I.tick)
    return (I.bc[i] - I.tick) if d == 1 else (I.ac[i] + I.tick)


def walk(I, i0, d, entry, sl, tp, iend, hook=None):
    """Hold from minute i0 (entry minute, entry at its open or inside it) until stop / target / time.
    iend = index of the time-exit minute (exit at its open); if iend is None exit at the close of the last minute
    handled by the caller via 'last'. hook(j, sl) -> (new_sl, close_now) called at the open of each minute j > i0.
    Returns (exit_index, exit_price, why, final_sl)."""
    tick = I.tick
    # flat before any session break (CME daily halt, holiday early close): if the market stops for > 45 min before the
    # planned exit, exit at the close of the last minute before the break
    brk = False
    if iend > i0:
        g = np.flatnonzero(np.diff(I.ns[i0:iend + 1]) > 45 * 60 * 10 ** 9)
        if len(g): iend = i0 + g[0] + 1; brk = True
    j = i0
    while j < iend:
        if j > i0 and hook is not None:
            nsl, close_now = hook(j, sl)
            if close_now: return j, exit_market(I, j, d), 'trail_cross', sl
            sl = nsl
        if d == 1:
            if I.bl[j] <= sl:
                px = sl if j == i0 else min(sl, I.bo[j])
                return j, px - tick, 'sl', sl
            if tp is not None and j > i0 and I.bh[j] >= tp:
                return j, max(tp, I.bo[j]), 'tp', sl
        else:
            if I.ah[j] >= sl:
                px = sl if j == i0 else max(sl, I.ao[j])
                return j, px + tick, 'sl', sl
            if tp is not None and j > i0 and I.al[j] <= tp:
                return j, min(tp, I.ao[j]), 'tp', sl
        j += 1
    if brk: return iend - 1, exit_market(I, iend - 1, d, at='close'), 'session_end', sl
    return iend, exit_market(I, iend, d), 'time', sl


def stop_trigger(I, lo_i, hi_i, d, level):
    """First minute in [lo_i, hi_i) where a stop entry at level triggers; returns (index, fill) or (None, None)."""
    if hi_i <= lo_i: return None, None
    if d == 1:
        k = np.flatnonzero(I.ah[lo_i:hi_i] >= level)
        if len(k) == 0: return None, None
        i = lo_i + k[0]; return i, max(level, I.ao[i]) + I.tick
    k = np.flatnonzero(I.bl[lo_i:hi_i] <= level)
    if len(k) == 0: return None, None
    i = lo_i + k[0]; return i, min(level, I.bo[i]) - I.tick


def rec(name, I, d, ei, entry, sl0, xi, xp, why, extra=None):
    r = dict(strategy=name, day=pd.Timestamp(I.ct_day[ei]), dir=d, etime=pd.Timestamp(I.ct[ei]), entry=entry, sl0=sl0,
             xtime=pd.Timestamp(I.ct[min(xi, I.n - 1)]), exit=xp, why=why, risk_pts=abs(entry - sl0), pnl_pts=d * (xp - entry))
    if extra: r.update(extra)
    return r


# ------------------------------------------------------------------ bars / indicators
def bars(I, minutes):
    """Bars of `minutes` length aligned on UTC (= CT/NY alignment for 5/15/30). Returns DataFrame with first/last row index."""
    key = (I.ns // (minutes * 60 * 10 ** 9)) * (minutes * 60 * 10 ** 9)
    st = np.flatnonzero(np.r_[True, key[1:] != key[:-1]]); en = np.r_[st[1:], I.n]
    B = pd.DataFrame({'t': key[st], 'i0': st, 'i1': en})
    B['o'] = I.bo[st]; B['c'] = I.bc[en - 1]
    B['h'] = np.maximum.reduceat(I.bh, st); B['l'] = np.minimum.reduceat(I.bl, st)
    return B


def mt5_adx(B, period=14):
    h, l, c = B.h.values, B.l.values, B.c.values; n = len(B); pr = 2.0 / (period + 1)
    pdi = np.zeros(n); ndi = np.zeros(n); adx = np.zeros(n)
    for i in range(1, n):
        tp, tn = h[i] - h[i - 1], l[i - 1] - l[i]
        tp = max(tp, 0.0); tn = max(tn, 0.0)
        if tp > tn: tn = 0.0
        elif tp < tn: tp = 0.0
        else: tp = tn = 0.0
        tr = max(abs(h[i] - l[i]), abs(h[i] - c[i - 1]), abs(l[i] - c[i - 1]))
        PD = 100 * tp / tr if tr else 0.0; ND = 100 * tn / tr if tr else 0.0
        pdi[i] = PD * pr + pdi[i - 1] * (1 - pr); ndi[i] = ND * pr + ndi[i - 1] * (1 - pr)
        s = pdi[i] + ndi[i]; dx = 100 * abs(pdi[i] - ndi[i]) / s if s else 0.0
        adx[i] = dx * pr + adx[i - 1] * (1 - pr)
    return adx


def session_atr_table(I, start_min=0, end_min=960, period=14, sma=15):
    """SAPSAN CSessionATR: value for each CT day D, from sessions in the ~115 calendar days before D."""
    m = (I.ct_min >= start_min) & (I.ct_min < end_min)
    days = I.ct_day[m]
    S = pd.DataFrame({'d': days, 'h': I.bh[m], 'l': I.bl[m], 'c': I.bc[m]}).groupby('d').agg(h=('h', 'max'), l=('l', 'min'), c=('c', 'last'))
    sd = S.index.values; sh, sl_, sc = S.h.values, S.l.values, S.c.values
    need = period + sma + 1; calDays = math.ceil((need + 40) * 1.5) + 10
    out = {}
    all_days = np.unique(I.ct_day)
    for D in all_days:
        lo = np.searchsorted(sd, D - np.timedelta64(calDays, 'D')); hi = np.searchsorted(sd, D)
        cnt = hi - lo
        if cnt < need: continue
        H, L, C = sh[lo:hi], sl_[lo:hi], sc[lo:hi]
        prev = 0.0; seed = 0.0; tail = []
        for i in range(1, cnt):
            pc = C[i - 1]; tr = max(H[i] - L[i], abs(H[i] - pc), abs(pc - L[i]))
            if i <= period:
                seed += tr
                if i == period: prev = seed / period
            else: prev = (prev * (period - 1) + tr) / period
            if i >= period: tail.append(prev)
        tail = tail[-sma:]
        if tail: out[D] = sum(tail) / len(tail)
    return out
