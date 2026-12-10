"""Viewer Nasdaq trend strategy (Algovibes 2026-12-06) - exactly SPEC.md.
Implementation details not in SPEC (logged in README before results were read):
- Indicators (SMA, 8-bar high/low, ER, ATR) run on a continuous series of 5-min RTH bars of FULL days only
  (index CFDs have no overnight bars 2015-05..2018-03, so RTH-only keeps every year comparable).
- Missing M1 minutes inside a day are forward-filled from the last close (flat minute).
"""
import os, time, numpy as np, pandas as pd
from duka_local import load
H = os.path.dirname(os.path.abspath(__file__)); OUT = f'{H}/results'; os.makedirs(OUT, exist_ok=True)
#        tz, session open (min), length, first/last signal-close minute, flat minute
MK = {'US100': ('America/New_York', 570, 390, 10, 330, 385),
      'US500': ('America/New_York', 570, 390, 10, 330, 385),
      'GER40': ('Europe/Berlin', 540, 510, 10, 480, 505)}
BASE = dict(sma=16, brk=8, er=0.40, stop=2.0, trail=3.5, ema=False)
START = '2013-05-23'
_D = {}


def prep(sym):
    if sym in _D: return _D[sym]
    tz, a, L, e0, e1, fl = MK[sym]
    d = load(sym); d = d[d.index >= '2013-05-22 18:00']
    loc = d.index.tz_localize('UTC').tz_convert(tz).tz_localize(None)
    k = (loc.hour * 60 + loc.minute).values - a
    keep = (k >= 0) & (k < L) & (loc.dayofweek < 5)
    d, k, lab = d[keep], k[keep], loc[keep].normalize()
    days = np.unique(lab.values); S = len(days); row = np.searchsorted(days, lab.values)
    M = {}
    for c in ['bid_open', 'bid_high', 'bid_low', 'bid_close', 'ask_open', 'ask_high', 'ask_low', 'ask_close']:
        m = np.full((S, L), np.nan); m[row, k] = d[c].values; M[c] = m
    full = np.isfinite(M['bid_close']).sum(1) >= 300
    for s in ('bid', 'ask'):
        cf = pd.DataFrame(M[f'{s}_close']).ffill(axis=1).bfill(axis=1).values
        for f in ('open', 'high', 'low'):
            M[f'{s}_{f}'] = np.where(np.isfinite(M[f'{s}_{f}']), M[f'{s}_{f}'], cf)
        M[f'{s}_close'] = cf
    nb = L // 5; r = lambda m: m.reshape(S, nb, 5)
    B = dict(O=r(M['bid_open'])[:, :, 0], H=r(M['bid_high']).max(2), L=r(M['bid_low']).min(2), C=r(M['bid_close'])[:, :, 4])
    # noise band: sigma[j, m] = mean over last 14 full days of |close_m / open_day - 1|
    O = M['bid_open'][:, 0]; rel = np.abs(M['bid_close'] / O[:, None] - 1)
    fidx = np.flatnonzero(full); UB = np.full((S, nb), np.nan); LB = UB.copy(); ok = np.zeros(S, bool)
    mm = np.arange(nb) * 5 + 4
    for j in range(1, S):
        h = fidx[fidx < j][-14:]
        if len(h) < 14 or not full[j]: continue
        sig = rel[h][:, mm].mean(0); C1 = M['bid_close'][j - 1, -1]
        UB[j] = max(O[j], C1) * (1 + sig); LB[j] = min(O[j], C1) * (1 - sig); ok[j] = True
    dd = dict(days=pd.to_datetime(days), M=M, B=B, UB=UB, LB=LB, ok=ok, full=full, fidx=fidx, nb=nb, S=S,
              e0=e0, e1=e1, fl=fl)
    _D[sym] = dd
    return dd


def signals(dd, P):
    fidx, nb, S = dd['fidx'], dd['nb'], dd['S']; B = dd['B']
    C = pd.Series(B['C'][fidx].ravel()); Hh = pd.Series(B['H'][fidx].ravel()); Ll = pd.Series(B['L'][fidx].ravel())
    ma = C.ewm(span=P['sma'], adjust=False).mean() if P['ema'] else C.rolling(P['sma']).mean()
    up, dn = ma > ma.shift(1), ma < ma.shift(1)
    hh, ll = Hh.rolling(P['brk']).max().shift(1), Ll.rolling(P['brk']).min().shift(1)
    er = (C - C.shift(20)).abs() / C.diff().abs().rolling(20).sum()
    tr = pd.concat([Hh - Ll, (Hh - C.shift(1)).abs(), (Ll - C.shift(1)).abs()], axis=1).max(axis=1)
    atr = tr.ewm(alpha=1 / 14, adjust=False).mean()
    back = lambda s: (lambda a: (lambda o: (o.__setitem__(fidx, a.reshape(len(fidx), nb)), o)[1])(np.full((S, nb), np.nan)))(np.asarray(s, float))
    Cm, ATR = back(C), back(atr)
    bclose = (np.arange(nb) + 1) * 5; win = (bclose >= dd['e0']) & (bclose <= dd['e1'])
    base = dd['ok'][:, None] & win[None, :] & (back(er) > P['er'])
    L_ = base & (back(up) == 1) & (Cm > back(ma)) & (Cm > back(hh)) & (Cm > dd['UB'])
    S_ = base & (back(dn) == 1) & (Cm < back(ma)) & (Cm < back(ll)) & (Cm < dd['LB'])
    return L_, S_, ATR


def trade(dd, j, b, dr, ATR, P, trail, slip):
    M, B, fl = dd['M'], dd['B'], dd['fl']; k = 5 * (b + 1)
    if k >= fl or not np.isfinite(ATR[j, b]) or ATR[j, b] <= 0: return None
    BO, BL, AO, AH = M['bid_open'][j], M['bid_low'][j], M['ask_open'][j], M['ask_high'][j]
    slip = slip if slip >= 0 else -slip * AO[k]   # negative slip = fraction of price (post-hoc sensitivity, README)
    if dr > 0: e = AO[k] + slip; stop = e - P['stop'] * ATR[j, b]; ext = -np.inf
    else: e = BO[k] - slip; stop = e + P['stop'] * ATR[j, b]; ext = np.inf
    risk = abs(e - stop); bb = b + 1
    while True:
        k0 = 5 * bb
        for kk in range(k0, min(k0 + 5, fl)):
            if dr > 0 and BL[kk] <= stop: return (min(stop, BO[kk]) - slip - e) / risk, kk
            if dr < 0 and AH[kk] >= stop: return (e - max(stop, AO[kk]) - slip) / risk, kk
        if k0 + 5 >= fl:
            x = BO[fl] - slip if dr > 0 else AO[fl] + slip
            return ((x - e) if dr > 0 else (e - x)) / risk, fl
        if trail:
            if dr > 0: ext = max(ext, B['H'][j, bb]); stop = max(stop, ext - trail * ATR[j, bb])
            else: ext = min(ext, B['L'][j, bb]); stop = min(stop, ext + trail * ATR[j, bb])
        bb += 1


def backtest(sym, P=None, trail='P', slip=0.0, start=START, end='2026-10-31'):
    P = dict(BASE, **(P or {})); trail = P['trail'] if trail == 'P' else trail
    dd = prep(sym); L_, S_, ATR = signals(dd, P); days = dd['days']; out = []
    js = np.flatnonzero(dd['ok'] & (days >= start) & (days < end))
    for j in js:
        cand = np.flatnonzero(L_[j] | S_[j]); free = -1
        for b in cand:
            if 5 * (b + 1) <= free: continue
            dr = 1 if L_[j, b] else -1; res = trade(dd, j, b, dr, ATR, P, trail, slip)
            if res is None: continue
            out.append((days[j], j, int(b), dr, res[0])); free = res[1]
    t = pd.DataFrame(out, columns=['date', 'j', 'b', 'dir', 'R'])
    return t, days[js]


if __name__ == '__main__':
    t0 = time.time(); prep('US100'); t1 = time.time()
    tr, td = backtest('US100', slip=1.0); t2 = time.time()
    print(f'prep {t1-t0:.1f}s  backtest {t2-t1:.1f}s  trades {len(tr)}')
    for a, b in (('2013', '2019'), ('2020', '2026')):
        x = tr[(tr.date >= a) & (tr.date <= f'{b}-12-31')].R
        print(a, b, 'n', len(x), 'R %.1f' % x.sum(), 'PF %.2f' % (x[x > 0].sum() / -x[x < 0].sum()), 'win %.0f%%' % (100 * (x > 0).mean()))
