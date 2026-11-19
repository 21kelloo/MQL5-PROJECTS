"""6AM+ Pending Breakout (Pine v6, default inputs) replayed with TradingView broker-emulator rules (SPEC.md).
Usage: python3 pine6am.py DATA/MNQ_1m.pkl OUTDIR"""
import sys, os, numpy as np, pandas as pd

NY = 'America/New_York'
TFS = [1, 2, 3, 5, 10, 15, 30, 45, 60, 120, 180, 240]
RANGE_H, RANGE_M, MAXT = 6, 0, 1
RR = float(os.environ.get('RR', '1.0'))                     # Pine input 'Risk / Reward'
DIRS = os.environ.get('DIRS', 'BOTH')                       # BOTH, or LONG = only the buy stop is armed (not in the Pine file)
SLMODE = os.environ.get('SLMODE', 'Opposite Side')         # Pine input 'Stop Loss': 'Opposite Side' or 'Midpoint'


def resample(m, tf):
    """TradingView-style bars: aligned to the 18:00 New York session start, labelled by bar start (UTC)."""
    tl = m.index.tz_convert(NY).tz_localize(None)                                     # New York wall clock
    anchor = ((tl - pd.Timedelta(hours=18)).normalize() + pd.Timedelta(hours=18)).tz_localize(NY)   # 18:00 NY session start
    el = (m.index.tz_convert('UTC') - anchor.tz_convert('UTC'))
    k = (el // pd.Timedelta(minutes=tf)).astype(np.int64)
    key = anchor.tz_convert('UTC') + pd.to_timedelta(k * tf, unit='m')
    g = pd.DataFrame({'open': m.open.values, 'high': m.high.values, 'low': m.low.values, 'close': m.close.values,
                      'i': np.arange(len(m))}, index=key)
    b = g.groupby(level=0).agg(open=('open', 'first'), high=('high', 'max'), low=('low', 'min'), close=('close', 'last'),
                               i0=('i', 'first'), i1=('i', 'last'))
    return b


def path_ohlc(o, h, l, c):
    """TradingView: open closer to high -> O,H,L,C else O,L,H,C. First point is a jump (gap fill at open)."""
    if (h - o) < (o - l): return [(o, True), (h, False), (l, False), (c, False)]
    return [(o, True), (l, False), (h, False), (c, False)]


class Sim:
    def __init__(s):
        s.pos = 0; s.ep = s.et = None; s.ekind = None; s.moved = 0
        s.ent = {'L': None, 'S': None}                 # pending stop entries
        s.ex = {'L': None, 'S': None}                  # (sl, tp) exits attached to entry id
        s.trades = []; s.n_pyr = s.n_mod = s.n_rev = 0; s.t = None

    def close(s, p, why):
        s.trades.append((s.et, s.t, s.pos, s.ep, p, why, s.moved)); s.ex['L' if s.pos > 0 else 'S'] = None; s.pos = 0

    def fill_entry(s, side, p):
        if s.pos != 0:                                   # opposite position -> reverse
            s.n_rev += 1; s.close(p, 'reverse')
        s.pos = 1 if side == 'L' else -1; s.ep = p; s.et = s.t; s.ent[side] = None; s.moved = 0
        s.ent['S' if side == 'L' else 'L'] = None        # OCA cancel (max trades/day = 1)

    def orders(s):
        """active orders: (kind, price, action). kind: bs=buy stop, ss=sell stop, bl=buy limit, sl=sell limit"""
        out = []
        if s.ent['L'] is not None and s.pos != 1: out.append(('bs', s.ent['L'], ('E', 'L')))
        if s.ent['S'] is not None and s.pos != -1: out.append(('ss', s.ent['S'], ('E', 'S')))
        if s.pos == 1 and s.ex['L'] is not None:
            out.append(('ss', s.ex['L'][0], ('X', 'sl'))); out.append(('sl', s.ex['L'][1], ('X', 'tp')))
        if s.pos == -1 and s.ex['S'] is not None:
            out.append(('bs', s.ex['S'][0], ('X', 'sl'))); out.append(('bl', s.ex['S'][1], ('X', 'tp')))
        return out

    def do(s, act, p):
        if act[0] == 'E': s.fill_entry(act[1], p)
        else: s.close(p, act[1])

    def walk(s, pts):
        cur = None
        for p, jump in pts:
            if jump or cur is None:
                cur = p
                for _ in range(10):                     # marketable at this point -> fill at it (exits first)
                    mk = [x for x in s.orders() if (x[0] in ('bs', 'sl') and x[1] <= cur) or (x[0] in ('ss', 'bl') and x[1] >= cur)]
                    if not mk: break
                    mk.sort(key=lambda x: x[2][0] != 'X'); s.do(mk[0][2], cur)
                continue
            for _ in range(10):
                if p == cur: break
                up = p > cur
                hit = [x for x in s.orders() if (up and x[0] in ('bs', 'sl') and cur < x[1] <= p) or
                       (not up and x[0] in ('ss', 'bl') and p <= x[1] < cur)]
                if s.pos == 1 and s.ent['L'] is not None and ((up and cur < s.ent['L'] <= p)): s.n_pyr += 1
                if s.pos == -1 and s.ent['S'] is not None and ((not up and p <= s.ent['S'] < cur)): s.n_pyr += 1
                if not hit: cur = p; break
                hit.sort(key=lambda x: (abs(x[1] - cur), x[2][0] != 'X'))
                lv = hit[0][1]; s.do(hit[0][2], lv); cur = lv
                # anything now marketable at lv fills at lv
                for _ in range(10):
                    mk = [x for x in s.orders() if (x[0] in ('bs', 'sl') and x[1] <= cur) or (x[0] in ('ss', 'bl') and x[1] >= cur)]
                    if not mk: break
                    mk.sort(key=lambda x: x[2][0] != 'X'); s.do(mk[0][2], cur)
            else:
                raise RuntimeError('walk loop')


def run(m, tf, magnify):
    b = resample(m, tf)
    t = b.index; tn = t.tz_convert(NY)
    day = (tn.year * 10000 + tn.month * 100 + tn.day).values
    rts = (tn.tz_localize(None).normalize() + pd.Timedelta(hours=RANGE_H, minutes=RANGE_M)).tz_localize(NY)  # 06:00 NY that day
    past = np.asarray(t >= rts.tz_convert('UTC'))
    O, H, L, C, I0, I1 = (b[c].values for c in ('open', 'high', 'low', 'close', 'i0', 'i1'))
    mO, mH, mL, mC = (m[c].values for c in ('open', 'high', 'low', 'close'))
    s = Sim(); trades_today = 0; prevpos = 0; n_arm = 0
    for i in range(len(b)):
        s.t = t[i]
        # 1) orders work during the bar (placed at earlier closes)
        if s.pos != 0 or s.ent['L'] is not None or s.ent['S'] is not None:
            if magnify:
                pts = []
                for j in range(I0[i], I1[i] + 1): pts += path_ohlc(mO[j], mH[j], mL[j], mC[j])
            else:
                pts = path_ohlc(O[i], H[i], L[i], C[i])
            s.walk(pts)
        # 2) script at bar close, in Pine order
        newday = i == 0 or day[i] != day[i - 1]
        if newday: trades_today = 0
        can = trades_today < MAXT
        rbar = past[i] and not (past[i - 1] if i > 0 else False)
        if rbar and can:
            eL, eS, mid = H[i], L[i], (H[i] + L[i]) / 2.0
            slL = eS if SLMODE == 'Opposite Side' else mid; rkL = eL - slL
            slS = eL if SLMODE == 'Opposite Side' else mid; rkS = slS - eS
            if DIRS == 'LONG': rkS = 0.0
            if (rkL > 0 or rkS > 0) and s.pos != 0: s.n_mod += 1; s.moved += 1   # strategy.exit re-armed: same id moves open SL/TP
            if rkL > 0: s.ent['L'] = eL; s.ex['L'] = (slL, eL + rkL * RR)
            if rkS > 0: s.ent['S'] = eS; s.ex['S'] = (slS, eS - rkS * RR)
            if rkL > 0 or rkS > 0: n_arm += 1
        started = (s.pos > 0 and prevpos <= 0) or (s.pos < 0 and prevpos >= 0)
        if started:
            trades_today += 1
            if trades_today >= MAXT: s.ent['L'] = s.ent['S'] = None
        if newday: s.ent['L'] = s.ent['S'] = None
        prevpos = s.pos
    if s.pos != 0: s.t = t[-1]; s.close(C[-1], 'end')
    x = pd.DataFrame(s.trades, columns=['open', 'close', 'dir', 'entry', 'exit', 'why', 'exit_moved'])
    return x, dict(tf=tf, magnify=magnify, bars=len(b), armed=n_arm, reversals=s.n_rev, exit_moved=s.n_mod, pyr_skips=s.n_pyr)


if __name__ == '__main__':
    m = pd.read_pickle(sys.argv[1]); out = sys.argv[2]; os.makedirs(out, exist_ok=True)
    tfs = [int(a) for a in sys.argv[3].split(',')] if len(sys.argv) > 3 else TFS
    info = []
    for tf in tfs:
        for mg in (False, True):
            x, inf = run(m, tf, mg); info.append(inf); print(inf, 'trades', len(x), flush=True)
            x.to_csv(f'{out}/trades_tf{tf}_{"mag" if mg else "tv"}.csv.gz', index=False)
    pd.DataFrame(info).to_csv(f'{out}/run_info.csv', index=False)
