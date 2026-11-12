"""9:45 New York one-direction test on Dukascopy US100 M1 BID+ASK (rules: SPEC.md, fixed before running).
Usage: python3 nq945.py PATH_TO_US100_M1_bidask.pkl OUTDIR
The input is the duka_build.py frame (UTC index; open/high/low/close = BID, *_ask = ASK)."""
import os, sys, numpy as np, pandas as pd

LINES = ['ORM', 'VWAP', 'PDC', 'LONG']
STOPS = [0.0010, 0.0020, 0.0030]
TMULT = [0.5, 1.0, 2.0]


def days(d):
    d = d.copy(); d.index = d.index.tz_localize('UTC').tz_convert('America/New_York')
    mid = lambda c: (d[c] + d[c + '_ask'] if c != 'volume' else 0) / 2
    d['mo'], d['mh'], d['ml'], d['mc'] = mid('open'), mid('high'), mid('low'), mid('close')
    d['mins'] = d.index.hour * 60 + d.index.minute
    out, prev_close = [], None
    for day, g in d.groupby(d.index.date):
        g = g[(g.mins >= 570) & (g.mins < 960)]            # 09:30 .. 15:59
        if len(g) == 0: continue
        pre = g[g.mins < 585]                              # 09:30 .. 09:44
        post = g[g.mins >= 585]                            # 09:45 ..
        pc_today = g.mc.iloc[-1]
        ok = len(pre) == 15 and len(post) > 0 and post.mins.iloc[0] == 585
        if ok and prev_close is not None:
            sig = pre.mc.iloc[-1]
            tp = (pre.mh + pre.ml + pre.mc) / 3; v = (pre.volume + pre.volume_ask).clip(lower=1e-9)
            line = {'ORM': (pre.mh.max() + pre.ml.min()) / 2, 'VWAP': float((tp * v).sum() / v.sum()),
                    'PDC': prev_close, 'LONG': None}
            # path after entry: bid and ask OHLC; exit bar at 16:00 if present, else last bar of the day
            rest = d.loc[post.index[0]:]
            rest = rest[rest.index.date == day]
            out.append(dict(day=pd.Timestamp(day), sig=sig, line=line, post=post, rest=rest))
        prev_close = pc_today
    return out


def trade(D, line, stop, tm):
    sig, lv = D['sig'], D['line'][line]
    if line == 'LONG': dr = 1
    elif sig > lv: dr = 1
    elif sig < lv: dr = -1
    else: return None
    p = D['post']; r = D['rest']
    e = p.open_ask.iloc[0] if dr == 1 else p.open.iloc[0]
    S = e * stop; T = S * tm
    sl, tg = e - dr * S, e + dr * T
    A = p[['open', 'high', 'low', 'open_ask', 'high_ask', 'low_ask']].to_numpy()
    for b in A:
        if dr == 1:
            o, h, l = b[0], b[1], b[2]
            if o <= sl: return dict(dir=dr, entry=e, exit=o, why='stop_gap', R=(o - e) / S)
            if l <= sl: return dict(dir=dr, entry=e, exit=sl, why='stop', R=-1.0)
            if h >= tg: return dict(dir=dr, entry=e, exit=tg, why='target', R=tm)
        else:
            o, h, l = b[3], b[4], b[5]
            if o >= sl: return dict(dir=dr, entry=e, exit=o, why='stop_gap', R=(e - o) / S)
            if h >= sl: return dict(dir=dr, entry=e, exit=sl, why='stop', R=-1.0)
            if l <= tg: return dict(dir=dr, entry=e, exit=tg, why='target', R=tm)
    after = r[r.index.hour * 60 + r.index.minute >= 960]
    if len(after): x = after.open.iloc[0] if dr == 1 else after.open_ask.iloc[0]
    else: x = p.close.iloc[-1] if dr == 1 else p.close_ask.iloc[-1]
    return dict(dir=dr, entry=e, exit=x, why='close', R=dr * (x - e) / S)


def pf(r):
    l = -r[r <= 0].sum(); return round(r[r > 0].sum() / l, 2) if l > 0 else np.inf


def mdd(r):
    e = np.cumsum(r); return round(float((np.maximum.accumulate(np.r_[0, e])[1:] - e).max()), 1)


if __name__ == '__main__':
    src, out = sys.argv[1], sys.argv[2]; os.makedirs(out, exist_ok=True)
    DD = days(pd.read_pickle(src))
    yrs = (DD[-1]['day'] - DD[0]['day']).days / 365.25
    print('trading days', len(DD), DD[0]['day'].date(), DD[-1]['day'].date(), flush=True)
    T, rows = [], []
    for ln in LINES:
        for st in STOPS:
            for tm in TMULT:
                tr = [dict(day=D['day'], line=ln, stop=st, tmult=tm, **t) for D in DD
                      if (t := trade(D, ln, st, tm)) is not None]
                x = pd.DataFrame(tr); T.append(x); r = x.R.values
                y = x.groupby(x.day.dt.year).R.sum()
                rows.append(dict(line=ln, stop_pct=st * 100, tmult=tm, n=len(r), win=round((r > 0).mean() * 100, 1),
                                 PF=pf(r), avgR=round(r.mean(), 3), netR=round(r.sum(), 1), R_yr=round(r.sum() / yrs, 1),
                                 maxDD=mdd(r), years_pos=f'{(y > 0).sum()}/{len(y)}',
                                 **{f'R_{k}': round(v, 1) for k, v in y.items()}))
                print(rows[-1], flush=True)
    T = pd.concat(T, ignore_index=True); T.to_csv(f'{out}/trades.csv.gz', index=False)
    S = pd.DataFrame(rows); S.to_csv(f'{out}/summary.csv', index=False)
    # streaks: share of 18-trade windows with >= 15 wins, 1:1 variants
    st = []
    for (ln, s), g in T[T.tmult == 1.0].groupby(['line', 'stop']):
        w = (g.sort_values('day').R.values > 0).astype(int)
        k = np.convolve(w, np.ones(18, int), 'valid')
        st.append(dict(line=ln, stop_pct=s * 100, windows=len(k), share_15plus=round((k >= 15).mean() * 100, 2),
                       best_window_wins=int(k.max())))
    pd.DataFrame(st).to_csv(f'{out}/streaks_18.csv', index=False)
    print(pd.DataFrame(st).to_string(index=False))
