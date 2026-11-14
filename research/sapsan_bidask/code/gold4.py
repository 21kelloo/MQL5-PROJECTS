"""Gold strategies from nas_gold_v442.mq5 (SmashDay, GoldSpring, Range6J Gold, Donchian) on a bar path.
Each path bar is walked as MT5 "1 minute OHLC" does: O -> L -> H -> C for an up bar, O -> H -> L -> C for a down bar.
Prices in the data are bid; ask = bid + SPREAD. All times are broker server time (New York + 7 h)."""
import numpy as np, pandas as pd

SP = 0.30          # gold spread $ (overwritten per bar when SPP > 0)
SPP = 0.0001       # spread as a fraction of price (0.01% = $0.20 at $2000); 0 = use fixed SP


def set_sp(px):
    global SP
    if SPP > 0: SP = px * SPP
COMM_R = 0.02      # commission in R
SC = '/tmp/claude-0/-home-claude/23cfed6d-abb7-5b37-a534-9b5b5a3065a0/scratchpad/'


def utc_to_server(idx):
    return idx.tz_localize('UTC').tz_convert('America/New_York').tz_localize(None) + pd.Timedelta(hours=7)


def load_path(src):
    if src == 'm1':                                     # ts4blader, already server time, 2020-2025
        d = pd.read_pickle(SC + 'ac/m1.pkl')
    else:                                               # Dukascopy UTC: h1 2007-2023, m30 2007-2023, m15 2015-2023
        f = {'h1': 'XAUUSD_H1', 'm30': 'XAUUSD_M30', 'm15': 'XAUUSD_M15', 'm5': 'XAUUSD_M5'}[src]
        d = pd.read_csv(SC + f'gdata/sg/commodities/gold/{f}.csv', sep='\t', header=0,
                        names=['dt', 'open', 'high', 'low', 'close', 'volume'], parse_dates=['dt']).set_index('dt')
        d.index = utc_to_server(d.index)
    d = d[['open', 'high', 'low', 'close']].astype(float)
    d = d[~d.index.duplicated()].sort_index()
    return d[(d.high >= d.low) & (d.low > 0)]


def resample(d, rule):
    return d.resample(rule, label='left', closed='left').agg({'open': 'first', 'high': 'max', 'low': 'min', 'close': 'last'}).dropna()


class Engine:
    """Pending stop orders + positions, walked tick by tick (4 ticks per path bar)."""

    def __init__(self, tag):
        self.tag = tag; self.pend = []; self.pos = []; self.trades = []; self.q = None

    # ---- orders
    def stop_order(self, d, E, sl, tp, t, oco=None, retest=False):
        self.pend.append(dict(d=d, E=E, sl=sl, tp=tp, t=t, oco=oco, retest=retest))

    def market(self, d, bid, sl, tp, t, trail=None):
        e = bid + SP if d > 0 else bid
        risk = (e - sl) * d
        if risk <= 0: return None
        p = dict(d=d, e=e, sl=sl, tp=tp, risk=risk, t=t, trail=trail, best=e); self.pos.append(p); self.on_open(p); return p

    def on_open(self, p): pass          # hook (OCO, stop-and-reverse)

    def close(self, p, px, t, why):
        R = (px - p['e']) * p['d'] / p['risk'] - COMM_R
        self.trades.append((p['t'], t, p['d'], p['e'], R, why)); self.pos.remove(p)

    # ---- one price point
    def tick(self, bid, t, first):
        q = self.q if self.q is not None else bid
        ask = bid + SP
        for o in list(self.pend):
            if o not in self.pend: continue
            if o['retest'] and ((o['d'] > 0 and bid <= o['sl']) or (o['d'] < 0 and ask >= o['sl'])):
                self.pend.remove(o); continue
            hit = (ask >= o['E']) if o['d'] > 0 else (bid <= o['E'])
            if hit:
                was = (q + SP >= o['E']) if o['d'] > 0 else (q <= o['E'])
                fill = (ask if o['d'] > 0 else bid) if (first or was) else o['E']
                if o['d'] > 0: fill = max(fill, o['E'])
                else: fill = min(fill, o['E'])
                self.pend.remove(o)
                if o['oco'] is not None: self.pend = [x for x in self.pend if x['oco'] != o['oco']]
                risk = (fill - o['sl']) * o['d']
                if risk > 0:
                    p = dict(d=o['d'], e=fill, sl=o['sl'], tp=o['tp'], risk=risk, t=t, trail=None, best=fill)
                    self.pos.append(p); self.on_open(p)
        for p in list(self.pos):
            if p not in self.pos: continue
            d = p['d']; px = bid if d > 0 else ask          # exit side
            if p['trail']:
                arm, dist = p['trail']
                p['best'] = max(p['best'], px) if d > 0 else min(p['best'], px)
                if (p['best'] - p['e']) * d / p['e'] * 100 >= arm or (p['sl'] - p['e']) * d > 0:
                    cand = p['best'] * (1 - d * dist / 100)
                    if (cand - p['sl']) * d > 0: p['sl'] = cand
            if (px - p['sl']) * d <= 0:
                self.close(p, px if first else p['sl'], t, 'sl'); continue
            if p['tp'] and (px - p['tp']) * d >= 0:
                self.close(p, px if first else p['tp'], t, 'tp')
        self.q = bid

    def walk_bar(self, o, h, l, c, t):
        self.tick(o, t, True)
        if c >= o: self.tick(l, t, False); self.tick(h, t, False)
        else: self.tick(h, t, False); self.tick(l, t, False)
        self.tick(c, t, False)

    def result(self):
        return pd.DataFrame(self.trades, columns=['open', 'close', 'dir', 'entry', 'R', 'why'])


# =====================================================================  SmashDay (H4)
class SmashDay(Engine):
    def __init__(self, reward=2.0):
        super().__init__('SD'); self.reward = reward; self.last_dir = 0

    def on_open(self, p):            # stop-and-reverse: new position closes the opposite one at its fill
        for x in list(self.pos):
            if x is not p and x['d'] != p['d']:
                self.close(x, p['e'], p['t'], 'reverse')

    def on_new_bar(self, b1, b2, bid, t):
        self.pend = []                                   # cancel last bar's order
        sH, sL, sC = b1; yH, yL = b2
        if sH <= sL: return
        longS, shortS = sC < yL, sC > yH
        pdir = self.pos[0]['d'] if self.pos else 0
        rng = sH - sL
        if longS and pdir != 1:
            E, sl, tp = sH, sL, (sH + self.reward * rng if self.reward > 0 else 0)
            if E <= bid + SP: return                     # gap mode = skip
            self.stop_order(1, E, sl, tp, t)
        elif shortS and pdir != -1:
            E, sl, tp = sL, sH, (sL - self.reward * rng if self.reward > 0 else 0)
            if E >= bid: return
            self.stop_order(-1, E, sl, tp, t)


# =====================================================================  GoldSpring (H4, longs, Mon-Thu)
class GoldSpring(Engine):
    def __init__(self, rr=1.0, days=(0, 1, 2, 3), longs=True, shorts=False):
        super().__init__('GS'); self.rr = rr; self.days = days; self.longs = longs; self.shorts = shorts

    def on_new_bar(self, b1, b2, b3, bid, t):
        if pd.Timestamp(t).dayofweek not in self.days: return
        cO, cH, cL, cC = b1; bO, bH, bL, bC = b2
        if self.longs and len(self.pend) < 1:              # TryLong (max 1 pending, never expires)
            refLow = b3[2]
            if bL < refLow and cC > cO and cC > refLow:
                E = cH; sl = min(bL, cL); risk = E - sl
                if risk > 0 and E > bid + SP:
                    self.stop_order(1, E, sl, E + self.rr * risk, t, retest=True)
        if self.shorts and len(self.pend) < 1:             # TryShort (same pending cap)
            refHigh = b3[1]
            if bH > refHigh and cC < cO and cC < refHigh:
                E = cL; sl = max(bH, cH); risk = sl - E
                if risk > 0 and E < bid:
                    self.stop_order(-1, E, sl, E - self.rr * risk, t, retest=True)


# =====================================================================  Donchian (H1 channel 175, signal on path-bar close)
class Donchian(Engine):
    def __init__(self, bars=175, sl=0.5, tp=1.0, arm=0.5, trail=0.1):
        super().__init__('DC'); self.n = bars; self.slp = sl; self.tpp = tp; self.trail = (arm, trail) if arm > 0 else None
        self.armL = self.armS = True


def run_smashday(path, h4):
    e = SmashDay(); T = path.index.values; P = path.values
    h4t = h4.index.values; H4 = h4.values
    nb = np.searchsorted(T, h4t)                         # first path bar of each H4 bar
    starts = set(nb[2:].tolist()); bar_of = {nb[k]: k for k in range(2, len(nb))}
    for i in range(len(T)):
        o, h, l, c = P[i]; set_sp(o)
        if i in starts:
            k = bar_of[i]
            e.tick(o, T[i], True)
            e.on_new_bar((H4[k - 1, 1], H4[k - 1, 2], H4[k - 1, 3]), (H4[k - 2, 1], H4[k - 2, 2]), o, T[i])
            if c >= o: e.tick(l, T[i], False); e.tick(h, T[i], False)
            else: e.tick(h, T[i], False); e.tick(l, T[i], False)
            e.tick(c, T[i], False)
        else:
            e.walk_bar(o, h, l, c, T[i])
    return e.result()


def run_goldspring(path, h4, **kw):
    e = GoldSpring(**kw); T = path.index.values; P = path.values
    H4 = h4.values; nb = np.searchsorted(T, h4.index.values)
    bar_of = {nb[k]: k for k in range(3, len(nb))}
    for i in range(len(T)):
        o, h, l, c = P[i]; set_sp(o)
        if i in bar_of:
            k = bar_of[i]
            e.tick(o, T[i], True)
            e.on_new_bar(H4[k - 1], H4[k - 2], H4[k - 3], o, h4.index.values[k])
            if c >= o: e.tick(l, T[i], False); e.tick(h, T[i], False)
            else: e.tick(h, T[i], False); e.tick(l, T[i], False)
            e.tick(c, T[i], False)
        else:
            e.walk_bar(o, h, l, c, T[i])
    return e.result()


def run_donchian(path, h1, bars=175):
    e = Donchian(bars); T = path.index.values; P = path.values
    up = h1.high.rolling(bars).max(); dn = h1.low.rolling(bars).min()
    # channel known at a path bar = channel of the H1 bars CLOSED before it
    lab = h1.index + pd.Timedelta(hours=1)
    UP = pd.Series(up.values, index=lab).reindex(path.index, method='ffill').values
    DN = pd.Series(dn.values, index=lab).reindex(path.index, method='ffill').values
    prev_c = None
    for i in range(len(T)):
        o, h, l, c = P[i]; set_sp(o)
        e.tick(o, T[i], True)
        if prev_c is not None and not np.isnan(UP[i]):
            u, dd = UP[i], DN[i]; mid = (u + dd) / 2
            if not e.armL and prev_c < mid: e.armL = True
            if not e.armS and prev_c > mid: e.armS = True
            if prev_c > u and e.armL:
                px = o + SP
                if e.market(1, o, px * (1 - e.slp / 100), px * (1 + e.tpp / 100), T[i], e.trail): e.armL = False
            elif prev_c < dd and e.armS:
                px = o
                if e.market(-1, o, px * (1 + e.slp / 100), px * (1 - e.tpp / 100), T[i], e.trail): e.armS = False
        if c >= o: e.tick(l, T[i], False); e.tick(h, T[i], False)
        else: e.tick(h, T[i], False); e.tick(l, T[i], False)
        e.tick(c, T[i], False)
        prev_c = c
    return e.result()


def run_range6j(path, rs=100, re_=400, close_min=1140, fri_close=1135, rng_src=None, rng_step=5):
    """Range from bars whose open time is in [rs, re_) minutes after 17:00 CT; orders at re_; close at close_min."""
    e = Engine('RG')
    srv = path.index
    ct = srv - pd.Timedelta(hours=8)                          # CT = server - 8 h
    sm = ((ct.hour * 60 + ct.minute) - 17 * 60) % 1440        # minutes after the 17:00 CT day start
    sday = (ct - pd.Timedelta(hours=17)).normalize()
    src = rng_src if rng_src is not None else path
    sct = src.index - pd.Timedelta(hours=8)
    ssm = ((sct.hour * 60 + sct.minute) - 17 * 60) % 1440
    sd2 = (sct - pd.Timedelta(hours=17)).normalize()
    inr = (ssm >= rs) & (ssm < re_)
    g = src[inr].groupby(sd2[inr]).agg(hi=('high', 'max'), lo=('low', 'min'), n=('high', 'size'))
    need = max(6, (re_ - rs) // 10) * 5 // rng_step
    g = g[g.n >= need]
    T = srv.values; P = path.values; SM = np.asarray(sm); SD = sday.values; DOW = np.asarray(ct.dayofweek)
    placed_day = None; closed_day = None
    for i in range(len(T)):
        o, h, l, c = P[i]; set_sp(o); d = SD[i]; m = SM[i]
        e.tick(o, T[i], True)
        cm = fri_close if DOW[i] == 4 else close_min
        if m >= cm and closed_day != d:
            closed_day = d; e.pend = []
            for p in list(e.pos): e.close(p, o if p['d'] > 0 else o + SP, T[i], 'time')
        if m >= re_ and m < cm and placed_day != d and closed_day != d:
            placed_day = d
            if m <= re_ + 30 and d in g.index:
                hi, lo = g.at[d, 'hi'], g.at[d, 'lo']; size = hi - lo
                if size > 0:
                    oc = len(e.trades)
                    up = o + SP >= hi; dn = o <= lo
                    if up and not dn: e.market(1, o, hi - size, 0, T[i])
                    elif not up: e.stop_order(1, hi, hi - size, 0, T[i], oco=d)
                    if dn and not up: e.market(-1, o, lo + size, 0, T[i])
                    elif not dn: e.stop_order(-1, lo, lo + size, 0, T[i], oco=d)
                    if len(e.pos) and (up != dn):             # [fix 2026-11-15] the EA's OCO also fires on a MARKET fill:
                        e.pend = [x for x in e.pend if x['oco'] != d]   # no opposite stop order survives a market entry
        if c >= o: e.tick(l, T[i], False); e.tick(h, T[i], False)
        else: e.tick(h, T[i], False); e.tick(l, T[i], False)
        e.tick(c, T[i], False)
    return e.result()


def stats(df, yrs=None):
    if len(df) < 5: return dict(n=len(df))
    R = df.R.values; w = R > 0
    eq = np.cumsum(R); dd = eq - np.maximum.accumulate(np.concatenate(([0], eq)))[1:]
    s = mx = 0
    for x in R:
        if x <= -0.5: s += 1; mx = max(mx, s)
        elif x > 0.05: s = 0
    gl = -R[~w].sum()
    yrs = yrs or max((df.close.max() - df.open.min()).days / 365.25, 0.1)
    return dict(n=len(R), win=round(w.mean() * 100, 1), netR=round(R.sum(), 1), R_yr=round(R.sum() / yrs, 1),
                PF=round(R[w].sum() / gl, 2) if gl > 0 else np.inf, maxDD=round(-dd.min(), 1), streak=mx,
                ret_dd=round(R.sum() / max(-dd.min(), 1e-9), 2))
