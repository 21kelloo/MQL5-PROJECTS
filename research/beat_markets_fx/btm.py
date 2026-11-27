"""Beat the Markets guidebook - 3 FX strategies, exactly as SPEC.md. Dukascopy BID/ASK data only.
Usage: python3 btm.py  -> writes results/*.csv and prints summaries."""
import os, sys, numpy as np, pandas as pd
H = os.path.dirname(os.path.abspath(__file__)); OUT = f'{H}/results'; os.makedirs(OUT, exist_ok=True)
DUKA = '/home/claude/fxresearch/duka/'; REPO_M1 = '/home/claude/mql5-projects/data/dukascopy/M1/'
COLS = ['bo', 'bh', 'bl', 'bc', 'ao', 'ah', 'al', 'ac']


def norm_pkl(df):
    d = df.rename(columns={'open': 'bo', 'high': 'bh', 'low': 'bl', 'close': 'bc',
                           'open_ask': 'ao', 'high_ask': 'ah', 'low_ask': 'al', 'close_ask': 'ac'})
    return d[COLS]


def load_usdjpy_m1():
    a = norm_pkl(pd.read_pickle(DUKA + 'USDJPY_M1L_bidask.pkl'))          # 2013-01-01 .. 2026-10-30
    b = norm_pkl(pd.read_pickle(DUKA + 'USDJPY_M1W_bidask.pkl'))          # 2025-03 .. 2026-11-13
    b = b[b.index > a.index[-1]]
    return pd.concat([a, b]).sort_index()


def load_eurusd_m1():
    fs = sorted(f for f in os.listdir(REPO_M1 + 'EURUSD'))
    d = pd.concat(pd.read_csv(REPO_M1 + 'EURUSD/' + f, index_col='time_utc', parse_dates=True) for f in fs)
    d = d.rename(columns={'bid_open': 'bo', 'bid_high': 'bh', 'bid_low': 'bl', 'bid_close': 'bc',
                          'ask_open': 'ao', 'ask_high': 'ah', 'ask_low': 'al', 'ask_close': 'ac'})
    return d[COLS].sort_index()


def load_eurusd_h1():
    sys.path.insert(0, '/home/claude/mql5-projects/data/dukascopy/scripts')
    import duka_build as B
    os.environ['END_DAY'] = '2026-10-31'
    parts = {'BID': [], 'ASK': []}; empty = []
    for p in pd.period_range('2003-08', '2026-10', freq='M'):
        for s in ('BID', 'ASK'):
            fn = f'{DUKA}raw/EURUSD_{p.year}_{p.month:02d}_{s}.bi5'
            if not os.path.exists(fn): raise FileNotFoundError(fn)
            x = B.dec(fn, f'{p.year}-{p.month:02d}-01', 1e5); parts[s].append(x)
            if x is None: empty.append(f'{p}{s[0]}')
    df = B.assemble(parts)
    print('EURUSD H1', len(df), df.index[0], df.index[-1], 'empty month files:', empty, flush=True)
    return norm_pkl(df)


def sessionize(df):
    """NY time, session label = NY date of (t + 7h); drop Saturday/Sunday-labelled sessions."""
    ny = df.index.tz_localize('UTC').tz_convert('America/New_York')
    lab = (ny + pd.Timedelta(hours=7)).normalize().tz_localize(None)
    keep = lab.dayofweek < 5
    df = df[keep].copy(); ny = ny[keep]; lab = lab[keep]
    df['sess'] = lab; df['nymin'] = ny.hour * 60 + ny.minute; df['ny'] = ny.tz_localize(None)
    return df


def daily(df):
    g = df.groupby('sess')
    d = pd.DataFrame({'o': g.bo.first(), 'h': g.bh.max(), 'l': g.bl.min(), 'c': g.bc.last(), 'n': g.size()})
    # row ranges of each session inside df
    s = df.sess.values; starts = np.flatnonzero(np.r_[True, s[1:] != s[:-1]]); ends = np.r_[starts[1:], len(s)]
    d['i0'] = starts; d['i1'] = ends
    return d


# ---------------------------------------------------------------- strategy 1
def s1(df, pip=1e-4, sl_pips=200):
    D = daily(df); A = {c: df[c].values for c in COLS}
    o, h, l, c = D.o.values, D.h.values, D.l.values, D.c.values
    tr = []; pos = None; pend_entry = False; pend_exit = False
    for k in range(len(D)):
        i0, i1 = D.i0.iat[k], D.i1.iat[k]
        if pend_exit and pos is not None:
            px = A['bo'][i0]; tr.append(dict(pos, exit=px, xtime=df.ny.iat[i0], why='profit_close')); pos = None
        pend_exit = False
        if pend_entry and pos is None:
            e = A['ao'][i0]; pos = dict(sess=D.index[k], etime=df.ny.iat[i0], dir=1, entry=e, sl=e - sl_pips * pip,
                                        spread=(A['ao'][i0] - A['bo'][i0]) / pip, risk=sl_pips)
        pend_entry = False
        if pos is not None:
            for i in range(i0, i1):
                if A['bl'][i] <= pos['sl']:
                    px = min(pos['sl'], A['bo'][i]); tr.append(dict(pos, exit=px, xtime=df.ny.iat[i], why='sl')); pos = None; break
        if pos is not None and c[k] > pos['entry']: pend_exit = True
        if k >= 1 and h[k] > h[k - 1] and l[k] < l[k - 1] and c[k] < l[k - 1] and (pos is None or pend_exit):
            pend_entry = True
    t = pd.DataFrame(tr)
    t['pips'] = (t.exit - t.entry) / pip
    return t


# ---------------------------------------------------------------- strategy 2
def s2(df, improved, pip=0.01):
    D = daily(df); A = {c: df[c].values for c in COLS}
    o, h, l, c = D.o.values, D.h.values, D.l.values, D.c.values; tr = []
    for k in range(3, len(D)):
        b1, b2, b3 = k - 3, k - 2, k - 1
        lo = l[b2] < l[b1] and l[b2] < l[b3]; sh = h[b2] > h[b1] and h[b2] > h[b3]
        if improved:
            if D.index[k].dayofweek == 4: continue
            if lo and (c[b3] - c[b2]) / c[b2] > 0.005: lo = False
            if sh and (c[b2] - c[b3]) / c[b2] > 0.005: sh = False
        if not (lo or sh): continue
        Lv, Ls, Sv, Ss = h[b3], l[b3], l[b3], h[b3]
        i0, i1 = D.i0.iat[k], D.i1.iat[k]; pos = None
        for i in range(i0, i1):
            if pos is None:
                gl = lo and A['bh'][i] >= Lv; gs = sh and A['bl'][i] <= Sv
                if gl and gs:   # both levels inside one minute bar: take the one nearer the bar open
                    gl = abs(A['bo'][i] - Lv) <= abs(A['bo'][i] - Sv); gs = not gl
                if gl:
                    e = max(Lv, A['bo'][i]) + (A['ao'][i] - A['bo'][i])
                    pos = dict(dir=1, entry=e, sl=Ls, etime=df.ny.iat[i], spread=(A['ao'][i] - A['bo'][i]) / pip)
                elif gs:
                    e = min(Sv, A['bo'][i])
                    pos = dict(dir=-1, entry=e, sl=Ss, etime=df.ny.iat[i], spread=(A['ao'][i] - A['bo'][i]) / pip)
                if pos is None: continue
                pos['risk'] = abs(pos['entry'] - pos['sl']) / pip
                # same bar stop check (conservative)
            if pos['dir'] == 1 and A['bl'][i] <= pos['sl']:
                x = min(pos['sl'], A['bo'][i]) if df.ny.iat[i] != pos['etime'] else pos['sl']; why = 'sl'; break
            if pos['dir'] == -1 and A['ah'][i] >= pos['sl']:
                x = max(pos['sl'], A['ao'][i]) if df.ny.iat[i] != pos['etime'] else pos['sl']; why = 'sl'; break
        else:
            if pos is None: continue
            x = A['bc'][i1 - 1] if pos['dir'] == 1 else A['ac'][i1 - 1]; why = 'eod'
        if pos is None: continue
        tr.append(dict(pos, sess=D.index[k], exit=x, xtime=df.ny.iat[i] if why == 'sl' else df.ny.iat[i1 - 1], why=why))
    t = pd.DataFrame(tr); t['pips'] = t.dir * (t.exit - t.entry) / pip
    return t


# ---------------------------------------------------------------- strategy 3
def s3(df, pip=0.01, sl_pips=150):
    D = daily(df); A = {c: df[c].values for c in COLS}; nm = df.nymin.values; nyd = df.ny.dt.normalize().values
    o, c = D.o.values, D.c.values; tr = []
    for k in range(1, len(D)):
        if c[k - 1] == o[k - 1]: continue
        d = 1 if c[k - 1] > o[k - 1] else -1
        i0, i1 = D.i0.iat[k], D.i1.iat[k]; sday = D.index[k].to_datetime64()
        idx = np.arange(i0, i1); first_eve = nyd[i0] != sday          # bars of the evening before the session date
        eve = idx[(nyd[idx] != sday)]
        rng = eve[(nm[eve] >= 17 * 60) & (nm[eve] < 21 * 60 + 30)]
        win = eve[(nm[eve] >= 21 * 60 + 30) & (nm[eve] < 23 * 60 + 30)]
        if len(rng) == 0 or len(win) == 0: continue
        lvl = A['bh'][rng].max() if d == 1 else A['bl'][rng].min()
        day = idx[nyd[idx] == sday]; ex = day[nm[day] >= 16 * 60 + 50]
        exit_i = ex[0] if len(ex) else i1 - 1; exit_at_open = len(ex) > 0
        pos = None
        for i in win:
            if d == 1 and A['bh'][i] >= lvl:
                e = max(lvl, A['bo'][i]) + (A['ao'][i] - A['bo'][i]); pos = dict(dir=1, entry=e, sl=e - sl_pips * pip, ei=i); break
            if d == -1 and A['bl'][i] <= lvl:
                e = min(lvl, A['bo'][i]); pos = dict(dir=-1, entry=e, sl=e + sl_pips * pip, ei=i); break
        if pos is None: continue
        i = pos['ei']; x = None; why = 'time'
        for j in range(i, exit_i):
            if d == 1 and A['bl'][j] <= pos['sl']: x = min(pos['sl'], A['bo'][j]) if j > i else pos['sl']; why = 'sl'; break
            if d == -1 and A['ah'][j] >= pos['sl']: x = max(pos['sl'], A['ao'][j]) if j > i else pos['sl']; why = 'sl'; break
        if x is None:
            j = exit_i
            if exit_at_open: x = A['bo'][j] if d == 1 else A['ao'][j]
            else: x = A['bc'][j] if d == 1 else A['ac'][j]
        tr.append(dict(sess=D.index[k], dir=d, entry=pos['entry'], sl=pos['sl'], etime=df.ny.iat[i], exit=x,
                       xtime=df.ny.iat[j], why=why, spread=(A['ao'][i] - A['bo'][i]) / pip, risk=sl_pips))
    t = pd.DataFrame(tr); t['pips'] = t.dir * (t.exit - t.entry) / pip
    return t


# ---------------------------------------------------------------- stats
def comm_pips(t, jpy):
    return 0.007 * t.entry if jpy else 0.7 + 0 * t.entry


def stats(p, R):
    if len(p) == 0: return dict(trades=0)
    w = p[p > 0].sum(); ls = -p[p < 0].sum(); r = p / R; eq = r.cumsum()
    return dict(trades=len(p), win=round(100 * (p > 0).mean(), 1), pf=round(w / ls, 2) if ls > 0 else np.inf,
                net_pips=round(p.sum(), 1), avg_pips=round(p.mean(), 2), net_R=round(r.sum(), 1),
                maxdd_R=round((eq.cummax().clip(lower=0) - eq).max(), 1))


def report(name, t, jpy, periods, info=()):
    t = t.copy(); t['year'] = t.sess.dt.year
    t['pips_c'] = t.pips - comm_pips(t, jpy)
    t.to_csv(f'{OUT}/{name}_trades.csv', index=False)
    rows = []
    for lab, a, b in list(periods) + list(info):
        s = t[(t.sess >= a) & (t.sess <= b)]
        for cost, col in (('no comm', 'pips'), ('$7/lot', 'pips_c')):
            rows.append(dict(strategy=name, period=lab, frm=a, to=b, cost=cost, **stats(s[col], s.risk),
                             avg_entry_spread=round(s.spread.mean(), 2) if len(s) else np.nan))
    S = pd.DataFrame(rows)
    Y = t.groupby('year').agg(trades=('pips', 'size'), win=('pips', lambda x: round(100 * (x > 0).mean(), 1)),
                              net_pips=('pips', 'sum'), net_pips_c=('pips_c', 'sum'),
                              net_R_c=('pips_c', lambda x: 0)).round(1)
    Y['net_R_c'] = (t.pips_c / t.risk).groupby(t.year).sum().round(1)
    Y.to_csv(f'{OUT}/{name}_by_year.csv')
    return S, Y


if __name__ == '__main__':
    pd.set_option('display.width', 250); pd.set_option('display.max_columns', 30)
    which = sys.argv[1:] or ['s1m1', 's2', 's3', 's1h1']
    allS = []
    if {'s2', 's3'} & set(which):
        uj = sessionize(load_usdjpy_m1()); print('USDJPY M1', len(uj), uj.ny.iat[0], uj.ny.iat[-1], flush=True)
        if 's2' in which:
            for imp, nm in ((False, 'S2_kangaroo_basic'), (True, 'S2_kangaroo_improved')):
                S, Y = report(nm, s2(uj, imp), True, [('A', '2013-01-01', '2020-09-30'), ('B', '2020-10-01', '2026-11-13')])
                allS.append(S); print(S.to_string(index=False)); print(Y.to_string())
        if 's3' in which:
            S, Y = report('S3_2h_breakout', s3(uj), True, [('A', '2013-01-01', '2018-12-31'), ('B', '2019-01-01', '2026-11-13')])
            allS.append(S); print(S.to_string(index=False)); print(Y.to_string())
    if 's1m1' in which:
        eu = sessionize(load_eurusd_m1()); print('EURUSD M1', len(eu), eu.ny.iat[0], eu.ny.iat[-1], flush=True)
        S, Y = report('S1_outside_bar_M1check', s1(eu), False, [('B', '2020-01-01', '2026-10-30')])
        allS.append(S); print(S.to_string(index=False)); print(Y.to_string())
    if 's1h1' in which:
        eh = sessionize(load_eurusd_h1())
        S, Y = report('S1_outside_bar', s1(eh), False, [('A', '2010-01-01', '2019-12-31'), ('B', '2020-01-01', '2026-10-30')],
                      [('info', '2003-08-01', '2009-12-31')])
        allS.append(S); print(S.to_string(index=False)); print(Y.to_string())
    pd.concat(allS).to_csv(f'{OUT}/summary_{"_".join(which)}.csv', index=False)
