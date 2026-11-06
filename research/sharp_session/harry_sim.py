"""Harry Sharp 'Story / Zone / Strat' session breakout, mechanised.
Data: ts4blader M1, server time = New York + 7h.  All P&L in R.
Rules (long; short is the mirror):
 1 Bias: previous D1 candle bullish AND previous completed H4 candle bullish (mixed -> no trade).
 2 Session window: NY 9:30-10:30 ET (16:30-17:30 server), London 3:00-4:00 ET (10:00-11:00 server).
 3 Range = the N signal bars before the breakout bar; range top = highest body (max(o,c)); needs >= 2 bearish bars.
 4 Breakout bar: bullish, closes above range top, previous bar closed <= range top (first close above),
   bar size (H-L) <= 50% of range height (wick high - wick low), body >= 50% of its size (no doji).
 5 Trigger: a later bar must first trade >= wickMin below its own open (bottom wick), THEN break the breakout
   bar high -> buy stop fills at that high.  A signal bar closing back <= range top cancels the setup.
 6 SL = breakout bar low.  TP = 1R  (variant: BE at 1R, TP 2R).  Hard time exit.
 One trade per session.
"""
import numpy as np, pandas as pd, sys

SC = '/tmp/claude-0/-home-claude/23cfed6d-abb7-5b37-a534-9b5b5a3065a0/scratchpad/ac/cache/'
FILES = {'NAS': 'US100', 'US500': 'US500', 'XAU': 'XAUUSD'}
SPF = {'NAS': 0.00008, 'US500': 0.00011, 'XAU': 0.0001}
SESS = {'NY': (16 * 60 + 30, 17 * 60 + 30, 19 * 60), 'LDN': (10 * 60, 11 * 60, 13 * 60)}

_cache = {}


def load(sym):
    if sym in _cache: return _cache[sym]
    d = pd.read_pickle(SC + FILES[sym] + '.pkl')[['open', 'high', 'low', 'close']].astype(float)
    d = d[~d.index.duplicated()].sort_index()
    _cache[sym] = d
    return d


def rs(d, rule):
    return d.resample(rule, label='left', closed='left').agg(
        {'open': 'first', 'high': 'max', 'low': 'min', 'close': 'last'}).dropna()


def run(sym, tf=5, sess='NY', mode='TP1', wick=0.2, bias=True, N=6, maxsize=0.5, longs=True, shorts=True,
        room=False, ret_trades=False):
    d = load(sym)
    sp_frac = SPF[sym]
    t1 = d.index.values.astype('datetime64[m]').astype(np.int64)  # minutes
    O, H, L, C = (d[c].values for c in ('open', 'high', 'low', 'close'))
    sb = rs(d, f'{tf}min')
    st = sb.index.values.astype('datetime64[m]').astype(np.int64)
    so, sh, sl, sc = (sb[c].values for c in ('open', 'high', 'low', 'close'))
    tr = np.maximum(sh - sl, np.maximum(abs(sh - np.r_[sc[0], sc[:-1]]), abs(sl - np.r_[sc[0], sc[:-1]])))
    atr = pd.Series(tr).rolling(14).mean().values
    atr = np.r_[np.nan, atr[:-1]]  # ATR known before bar opens
    D = rs(d, '1D'); H4 = rs(d, '4h')
    Ddir = pd.Series(np.sign(D.close.values - D.open.values), index=D.index.normalize())
    Dhi = D[['open', 'close']].max(axis=1); Dhi.index = D.index.normalize()
    H4dir = pd.Series(np.sign(H4.close.values - H4.open.values), index=H4.index)
    s0, s1, sx = SESS[sess]
    days = sorted(set(D.index.normalize()))
    trades = []
    for day in days:
        if day.weekday() >= 5: continue
        dmin = int(np.datetime64(day, 'm').astype(np.int64))
        ws, we, wx = dmin + s0, dmin + s1, dmin + sx
        prevD = Ddir[Ddir.index < day]
        if len(prevD) == 0: continue
        pd_dir = prevD.iloc[-1]
        h4start = pd.Timestamp(day) + pd.Timedelta(minutes=(s0 // 240) * 240) - pd.Timedelta(hours=4)
        if h4start not in H4dir.index: continue
        ph4 = H4dir[h4start]
        if bias:
            if pd_dir == 0 or pd_dir != ph4: continue
            dirs = [int(pd_dir) * (-1 if bias == 'against' else 1)]
        else:
            dirs = [1, -1]
        dirs = [x for x in dirs if (x == 1 and longs) or (x == -1 and shorts)]
        if not dirs: continue
        recentD = Dhi[Dhi.index < day].iloc[-5:].values
        # signal bars whose start is in [ws - N*tf, we)
        i0 = np.searchsorted(st, ws - (N + 1) * tf); i1 = np.searchsorted(st, we)
        done = False
        b = max(i0 + N, np.searchsorted(st, ws))
        while b < i1 and not done:
            if st[b] + tf > we: break
            found = None
            for dr in dirs:
                rng = slice(b - N, b)
                if st[b - N] < ws - (N + 30) * tf: continue  # gap / no continuous data
                bo, bh, bl, bc = so[b], sh[b], sl[b], sc[b]
                size = bh - bl
                rh = sh[rng].max() - sl[rng].min()
                if size <= 0 or rh <= 0 or not np.isfinite(atr[b]): continue
                if abs(bc - bo) < 0.5 * size or size > maxsize * rh: continue
                if dr == 1:
                    top = np.maximum(so[rng], sc[rng]).max()
                    if not (bc > bo and bc > top and sc[b - 1] <= top): continue
                    if (sc[rng] < so[rng]).sum() < 2: continue
                    found = (dr, top, bh, bl)
                else:
                    bot = np.minimum(so[rng], sc[rng]).min()
                    if not (bc < bo and bc < bot and sc[b - 1] >= bot): continue
                    if (sc[rng] > so[rng]).sum() < 2: continue
                    found = (dr, bot, bl, bh)
                break
            if not found: b += 1; continue
            dr, lvlR, entry_lvl, stop = found
            sp = sp_frac * entry_lvl
            R = abs(entry_lvl - stop)
            if R < 3 * sp: b += 1; continue
            wmin = wick * atr[b]
            if room:  # skip if a recent daily body high/low sits inside the 1R path
                if dr == 1 and np.any((recentD > entry_lvl) & (recentD < entry_lvl + R)): b += 1; continue
            # walk later signal bars
            j = b + 1; filled = None
            while j < len(st) and st[j] < we and filled is None:
                k0 = np.searchsorted(t1, st[j]); k1 = np.searchsorted(t1, st[j] + tf)
                if k0 >= k1: j += 1; continue
                bopen = O[k0]; armed = False
                for k in range(k0, k1):
                    o, h, l, c = O[k], H[k], L[k], C[k]
                    if dr == 1:
                        trig = entry_lvl - sp  # bid level at which ask = entry_lvl
                        if armed and o >= trig: filled = (k, max(entry_lvl, o + sp), 'open'); break
                        if c >= o:  # o-l-h-c
                            if bopen - l >= wmin: armed = True
                            if armed and h >= trig: filled = (k, entry_lvl, 'up'); break
                        else:  # o-h-l-c
                            if armed and h >= trig: filled = (k, entry_lvl, 'h1'); break
                            if bopen - l >= wmin: armed = True
                    else:
                        trig = entry_lvl
                        if armed and o <= trig: filled = (k, min(entry_lvl, o), 'open'); break
                        if c <= o:  # o-h-l-c
                            if h - bopen >= wmin: armed = True
                            if armed and l <= trig: filled = (k, entry_lvl, 'dn'); break
                        else:  # o-l-h-c
                            if armed and l <= trig: filled = (k, entry_lvl, 'l1'); break
                            if h - bopen >= wmin: armed = True
                if filled: break
                # bar closed: invalidation
                if (dr == 1 and sc[j] <= lvlR) or (dr == -1 and sc[j] >= lvlR): break
                j += 1
            if filled is None:
                b = j + 1; continue
            k, ep, how = filled
            done = True
            # manage trade
            R = abs(ep - stop) if dr == 1 else abs(stop - ep)
            if R <= 0: break
            tpR = 1.0 if mode == 'TP1' else 2.0
            tp = ep + dr * tpR * R
            cur_stop = stop; be_done = False; res = None
            kk = k; first = True
            while kk < len(t1) and res is None:
                if t1[kk] >= wx:
                    px = O[kk] if dr == 1 else O[kk] + sp
                    res = (px - ep) * dr / R; break
                o, h, l, c = O[kk], H[kk], L[kk], C[kk]
                if dr == 1:
                    # path points (bid)
                    if first:
                        pts = {'open': [h, l, c] if c < o else [l, h, c], 'up': [h, c], 'h1': [h, l, c]}[how]
                    else:
                        pts = [o, l, h, c] if c >= o else [o, h, l, c]
                    for p in pts:
                        if p <= cur_stop: res = (min(p, cur_stop) - ep) / R if p < cur_stop and p == o else (cur_stop - ep) / R; break
                        if p >= tp: res = tpR; break
                        if mode != 'TP1' and not be_done and p >= ep + R: cur_stop = ep; be_done = True
                else:
                    if first:
                        pts = {'open': [l, h, c] if c > o else [h, l, c], 'dn': [l, c], 'l1': [l, h, c]}[how]
                    else:
                        pts = [o, h, l, c] if c <= o else [o, l, h, c]
                    for p in pts:
                        a = p + sp
                        if a >= cur_stop: res = (ep - max(a, cur_stop)) / R if (a > cur_stop and p == o) else (ep - cur_stop) / R; break
                        if a <= tp: res = tpR; break
                        if mode != 'TP1' and not be_done and a <= ep - R: cur_stop = ep; be_done = True
                first = False; kk += 1
            if res is None: break
            trades.append((pd.Timestamp(t1[k] * 60, unit='s'), dr, ep, stop, R, res))
    tdf = pd.DataFrame(trades, columns=['time', 'dir', 'entry', 'stop', 'R', 'r'])
    return tdf if ret_trades else stats(tdf)


def stats(t):
    if len(t) == 0: return dict(n=0)
    r = t.r.values
    eq = np.cumsum(r); dd = (np.maximum.accumulate(np.r_[0, eq])[1:] - eq).max()
    pf = r[r > 0].sum() / max(1e-9, -r[r < 0].sum())
    yrs = (t.time.iloc[-1] - t.time.iloc[0]).days / 365.25
    return dict(n=len(r), perYr=round(len(r) / max(yrs, 0.1), 1), wr=round((r > 0).mean() * 100, 1),
                avgR=round(r.mean(), 3), totR=round(r.sum(), 1), pf=round(pf, 2), ddR=round(dd, 1))


if __name__ == '__main__':
    print(run('NAS', 5, 'NY'))
