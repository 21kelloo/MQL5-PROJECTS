"""US30 range breakout with ATR offset - exactly SPEC.md. Dukascopy US30 hourly BID/ASK."""
import os, sys, numpy as np, pandas as pd
H = os.path.dirname(os.path.abspath(__file__)); OUT = f'{H}/results' + ('_tp' if os.environ.get('AMEND', '0') == '1' else ''); os.makedirs(OUT, exist_ok=True)
SRC = '/home/claude/mql5-projects/data/dukascopy/H1/US30_H1_bidask.csv.gz'
START, END = '2018-04-01', '2026-10-30'
IS, OOS = ('2018-04-01', '2022-06-30'), ('2022-07-01', '2026-10-30')
RANGES = {'LON': (8, 11), 'ASIA': (1, 8)}; CLOSES = [18, 23]
OFFS = [0.0, 0.1, 0.25, 0.5, 1.0]; SLS = ['opp', 'pct0.5', 'pct1']; OCOS = [True, False]; TPS = [0.5, 1.0, 1.5, 2.0, 3.0, None]
AMEND = os.environ.get('AMEND', '0') == '1'
if not AMEND: TPS = [None]
SLIP = 3.0


def load():
    d = pd.read_csv(SRC, index_col='time_utc', parse_dates=True)
    d = d.rename(columns={f'{s}_{k}': f'{s[0]}{k[0]}' for s in ('bid', 'ask') for k in ('open', 'high', 'low', 'close')})
    ny = d.index.tz_localize('UTC').tz_convert('America/New_York').tz_localize(None); srv = ny + pd.Timedelta(hours=7)
    d['day'] = srv.normalize(); d['hr'] = srv.hour
    d = d[d.day.dt.dayofweek < 5].sort_index()
    g = d.groupby('day'); D = pd.DataFrame({'h': g.bh.max(), 'l': g.bl.min(), 'c': g.bc.last()})
    tr = np.maximum(D.h - D.l, np.maximum((D.h - D.c.shift()).abs(), (D.l - D.c.shift()).abs()))
    tr.iloc[0] = D.h.iloc[0] - D.l.iloc[0]
    atr = np.full(len(D), np.nan); a = tr.values
    atr[13] = a[:14].mean()
    for k in range(14, len(a)): atr[k] = (atr[k - 1] * 13 + a[k]) / 14
    D['atr_prev'] = pd.Series(atr, index=D.index).shift(1)      # known before the trading day
    return d, D


def leg(A, tb, xi, x_open, side, lvl, slmode, rng_opp):
    """One stop order on one day. Returns (entry_index_pos, dir, entry, sl, exit, why) or None."""
    if side == 1: hit = np.flatnonzero(A['bh'][tb] >= lvl)
    else: hit = np.flatnonzero(A['bl'][tb] <= lvl)
    if len(hit) == 0: return None
    return hit[0]


def fill(A, tb, k, side, lvl, slmode, rng_opp, xi, x_open, tp=None):
    i = tb[k]
    e = max(lvl, A['bo'][i]) + (A['ao'][i] - A['bo'][i]) if side == 1 else min(lvl, A['bo'][i])
    if slmode == 'opp': sl = rng_opp
    else: sl = e * (1 - side * float(slmode[3:]) / 100)
    R = abs(e - sl)
    if R <= 0 or (side == 1 and sl >= e) or (side == -1 and sl <= e): return None
    x = None; why = 'time'; tpp = None if tp is None else e + side * tp * R
    for j in range(i, xi):
        if side == 1 and A['bl'][j] <= sl: x = sl if j == i else min(sl, A['bo'][j]); why = 'sl'; break
        if side == -1 and A['ah'][j] >= sl: x = sl if j == i else max(sl, A['ao'][j]); why = 'sl'; break
        if tpp is not None and j > i:
            if side == 1 and A['bh'][j] >= tpp: x = max(tpp, A['bo'][j]); why = 'tp'; break
            if side == -1 and A['al'][j] <= tpp: x = min(tpp, A['ao'][j]); why = 'tp'; break
    if x is None:
        if x_open: x = A['bo'][xi] if side == 1 else A['ao'][xi]
        else: x = A['bc'][xi] if side == 1 else A['ac'][xi]
    return dict(dir=side, entry=e, sl=sl, exit=x, why=why, risk=R, R=side * (x - e) / R, R_slip=(side * (x - e) - SLIP) / R)


def run_setup(d, D, rs, re, ch):
    A = {c: d[c].values for c in ['bo', 'bh', 'bl', 'bc', 'ao', 'ah', 'al', 'ac']}; hr = d.hr.values; dy = d.day.values
    st = np.flatnonzero(np.r_[True, dy[1:] != dy[:-1]]); en = np.r_[st[1:], len(dy)]
    res = {(o, s, c, tp): [] for o in OFFS for s in SLS for c in OCOS for tp in TPS}
    for i0, i1 in zip(st, en):
        day = pd.Timestamp(dy[i0])
        if day < pd.Timestamp(START) or day > pd.Timestamp(END): continue
        atr = D.atr_prev.get(day, np.nan)
        if not np.isfinite(atr): continue
        h = hr[i0:i1]
        rg = np.flatnonzero((h >= rs) & (h < re)) + i0
        if len(rg) < 0.6 * (re - rs): continue
        tb = np.flatnonzero((h >= re) & (h < ch)) + i0
        if len(tb) == 0: continue
        xb = np.flatnonzero(h >= ch) + i0
        xi, x_open = (xb[0], True) if len(xb) else (i1 - 1, False)
        Hh, Ll = A['bh'][rg].max(), A['bl'][rg].min()
        for o in OFFS:
            lv_l, lv_s = Hh + o * atr, Ll - o * atr
            kl = leg(A, tb, xi, x_open, 1, lv_l, None, None); ks = leg(A, tb, xi, x_open, -1, lv_s, None, None)
            for s in SLS:
                for c in OCOS:
                    legs = []
                    if c:
                        if kl is None and ks is None: pass
                        elif ks is None or (kl is not None and kl < ks): legs = [(kl, 1, lv_l, Ll)]
                        elif kl is None or ks < kl: legs = [(ks, -1, lv_s, Hh)]
                        else:
                            i = tb[kl]; long = abs(A['bo'][i] - lv_l) <= abs(A['bo'][i] - lv_s)
                            legs = [(kl, 1, lv_l, Ll)] if long else [(ks, -1, lv_s, Hh)]
                    else:
                        if kl is not None: legs.append((kl, 1, lv_l, Ll))
                        if ks is not None: legs.append((ks, -1, lv_s, Hh))
                    for k, side, lvl, opp in legs:
                        for tp in TPS:
                            t = fill(A, tb, k, side, lvl, s, opp, xi, x_open, tp)
                            if t: t['day'] = day; res[(o, s, c, tp)].append(t)
    return {k: pd.DataFrame(v) for k, v in res.items()}


def st(r):
    if len(r) == 0: return dict(trades=0, win=np.nan, pf=np.nan, net_R=0.0, avg_R=np.nan, maxdd_R=np.nan)
    w, l = r[r > 0].sum(), -r[r < 0].sum(); eq = r.cumsum()
    return dict(trades=len(r), win=round(100 * (r > 0).mean(), 1), pf=round(w / l, 3) if l > 0 else np.inf,
                net_R=round(r.sum(), 1), avg_R=round(r.mean(), 3), maxdd_R=round((eq.cummax().clip(lower=0) - eq).max(), 1))


if __name__ == '__main__':
    pd.set_option('display.width', 260); pd.set_option('display.max_columns', 30); pd.set_option('display.max_rows', 400)
    d, D = load(); print('US30 H1', len(d), d.index[0], d.index[-1], flush=True)
    allv, chosen = [], []
    for rn, (rs, re) in RANGES.items():
        for ch in CLOSES:
            R = run_setup(d, D, rs, re, ch); rows = []
            for (o, s, c, tp), t in R.items():
                row = dict(setup=f'{rn}_close{ch}', offset_atr=o, sl=s, oco=c, tp='none' if tp is None else tp)
                if len(t):
                    t.to_csv(f'{OUT}/trades_{rn}_{ch}_{o}_{s}_{"oco" if c else "nooco"}_{tp}.csv', index=False)
                    i = t[(t.day >= IS[0]) & (t.day <= IS[1])]; q = t[(t.day >= OOS[0]) & (t.day <= OOS[1])]
                    row.update({f'IS_{k}': v for k, v in st(i.R).items()}); row.update({f'OOS_{k}': v for k, v in st(q.R).items()})
                    row['IS_pf_slip3'] = st(i.R_slip)['pf']; row['OOS_pf_slip3'] = st(q.R_slip)['pf']
                    row['OOS_net_R_slip3'] = st(q.R_slip)['net_R']
                rows.append(row)
            T = pd.DataFrame(rows); T['plateau'] = np.nan
            groups = [(T.sl == s) & (T.oco == c) & (T.offset_atr == o) for s in SLS for c in OCOS for o in OFFS] if AMEND else \
                     [(T.sl == s) & (T.oco == c) for s in SLS for c in OCOS]
            for g in groups:
                if True:
                    ix = T.index[g].tolist()
                    for n, k in enumerate(ix): T.loc[k, 'plateau'] = T.loc[ix[max(0, n - 1): n + 2], 'IS_pf'].mean()
            T['eligible'] = (T.IS_pf >= 1.10) & (T.IS_net_R > 0); T['chosen'] = False
            el = T[T.eligible]
            if len(el):
                k = el.plateau.idxmax(); T.loc[k, 'chosen'] = True; c = T.loc[k]
                res = 'PASS' if (c.OOS_pf >= 1.10 and c.OOS_net_R > 0) else 'FAIL'
                chosen.append(dict(result=res, **c.to_dict()))
            else:
                chosen.append(dict(setup=f'{rn}_close{ch}', result='FAIL (nothing eligible in-sample)'))
            allv.append(T); print(T.to_string(index=False), flush=True)
    pd.concat(allv).to_csv(f'{OUT}/all_variants.csv', index=False)
    C = pd.DataFrame(chosen); C.to_csv(f'{OUT}/chosen.csv', index=False)
    print(C[[c for c in ['setup', 'result', 'offset_atr', 'sl', 'oco', 'tp', 'IS_pf', 'IS_net_R', 'OOS_trades', 'OOS_pf', 'OOS_net_R', 'OOS_maxdd_R', 'OOS_pf_slip3'] if c in C]].to_string(index=False))
