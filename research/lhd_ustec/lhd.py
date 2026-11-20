"""LHD daily breakout on USTEC (SPEC.md). Usage: python3 lhd.py DUKA_DIR OUTDIR"""
import sys, os, numpy as np, pandas as pd
duka, out = sys.argv[1], sys.argv[2]; os.makedirs(out, exist_ok=True)
N = pd.read_pickle(f'{duka}/US100_M1A_bidask.pkl'); N = N[~N.index.duplicated()].sort_index()
N.index = N.index.tz_localize('UTC').tz_convert('America/New_York').tz_localize(None) + pd.Timedelta(hours=7)
N = N[N.index.dayofweek < 5]
t = N.index; day = t.normalize(); dow = t.dayofweek.values; hr = t.hour.values
bo, bh, bl = N.open.values, N.high.values, N.low.values
ao, ah, al = N.open_ask.values, N.high_ask.values, N.low_ask.values
bc, ac = N.close.values, N.close_ask.values
D = N.groupby(day).agg(h=('high', 'max'), l=('low', 'min'))
dk = day.values; ud = D.index.values; dpos = np.searchsorted(ud, dk)
PT = 0.01; OFF = 10 * PT


def run(sl_pts, refresh):
    SL, TP = sl_pts * PT, 3 * sl_pts * PT
    pend = {}                 # side -> (level, sl, tp)
    pos = []                  # list of dict(side, entry, sl, tp, t)
    trades = []; last_day = None; placed_today = True; ref = None
    for i in range(len(N)):
        newday = dk[i] != last_day
        if newday:
            last_day = dk[i]; j = dpos[i]
            ref = (D.h.iat[j - 1], D.l.iat[j - 1]) if j > 0 else None
            if dow[i] == 0: pend = {}                       # Monday cleanup
            if refresh: pend = {}
            placed_today = False
        if dow[i] == 4 and 18 <= hr[i] < 19: pend = {}       # Friday cleanup window
        # place (start of this bar, at its open prices)
        active = bool(pos) or bool(pend)
        if ref is not None and not placed_today and (refresh or not active) and not (dow[i] == 4 and 18 <= hr[i] < 19):
            rh, rl = ref
            if ao[i] < rh: lv = round(rh + OFF, 2); pend['L'] = (lv, lv - SL, lv + TP)
            if bo[i] > rl: lv = round(rl - OFF, 2); pend['S'] = (lv, lv + SL, lv - TP)
            placed_today = True
        # fills during the bar
        for s in list(pend):
            lv, sl, tp = pend[s]
            if s == 'L' and ah[i] >= lv:
                pos.append(dict(side=1, entry=max(lv, ao[i]), sl=sl, tp=tp, t=t[i])); del pend[s]
            elif s == 'S' and bl[i] <= lv:
                pos.append(dict(side=-1, entry=min(lv, bo[i]), sl=sl, tp=tp, t=t[i])); del pend[s]
        keep = []
        for p in pos:
            if p['side'] == 1:
                if bl[i] <= p['sl']: x = min(p['sl'], bo[i]) if p['t'] != t[i] else p['sl']; why = 'sl'
                elif bh[i] >= p['tp']: x = max(p['tp'], bo[i]) if p['t'] != t[i] else p['tp']; why = 'tp'
                else: keep.append(p); continue
            else:
                if ah[i] >= p['sl']: x = max(p['sl'], ao[i]) if p['t'] != t[i] else p['sl']; why = 'sl'
                elif al[i] <= p['tp']: x = min(p['tp'], ao[i]) if p['t'] != t[i] else p['tp']; why = 'tp'
                else: keep.append(p); continue
            trades.append((p['t'], t[i], p['side'], p['entry'], x, why, (x - p['entry']) * p['side'] / SL))
        pos = keep
    for p in pos:
        x = bc[-1] if p['side'] == 1 else ac[-1]
        trades.append((p['t'], t[-1], p['side'], p['entry'], x, 'end', (x - p['entry']) * p['side'] / SL))
    return pd.DataFrame(trades, columns=['open', 'close', 'dir', 'entry', 'exit', 'why', 'R'])


rows = []
for sl in (1000, 10000):
    for rf in (False, True):
        x = run(sl, rf); name = f'SL{sl}_{"daily_refresh" if rf else "as_coded"}'
        x.to_csv(f'{out}/trades_{name}.csv.gz', index=False)
        for per, m in (('all', x.close >= '2000'), ('2013-19', x.close < '2020'), ('2020-26', x.close >= '2020')):
            r = x.R[m]; w, l = r[r > 0].sum(), -r[r <= 0].sum(); e = r.cumsum()
            rows.append(dict(version=name, period=per, n=len(r), win=round((r > 0).mean() * 100, 1), PF=round(w / l, 2) if l else np.inf,
                             netR=round(r.sum(), 1), maxDD_R=round((e.cummax() - e).max(), 1), avgR=round(r.mean(), 3)))
        print(name, 'by year', x.groupby(x.close.dt.year).R.sum().round(1).to_dict(), 'exits', x.why.value_counts().to_dict(), flush=True)
T = pd.DataFrame(rows); print(T.to_string(index=False)); T.to_csv(f'{out}/summary.csv', index=False)
