"""SAPSAN range breakout on FX pairs - exactly SPEC.md. Dukascopy M1 BID/ASK only.
python3 fxrb.py  -> results/all_variants.csv, results/chosen.csv, results/by_year_chosen.csv, results/trades_*.csv (local)"""
import os, numpy as np, pandas as pd
MODE = os.environ.get('MODE', 'oco')            # 'oco' (SPEC) or 'nooco' (Amendment 1)
H = os.path.dirname(os.path.abspath(__file__)); OUT = f'{H}/results' + ('' if MODE == 'oco' else '_nooco'); os.makedirs(OUT, exist_ok=True)
REPO = '/home/claude/mql5-projects/data/dukascopy/M1/'; DUKA = '/home/claude/fxresearch/duka/'
C = ['bo', 'bh', 'bl', 'bc', 'ao', 'ah', 'al', 'ac']
PAIRS = {'EURUSD': (1e-4, ('2020-01-01', '2023-06-30'), ('2023-07-01', '2026-10-30')),
         'GBPUSD': (1e-4, ('2020-01-01', '2023-06-30'), ('2023-07-01', '2026-10-30')),
         'USDJPY': (1e-2, ('2013-01-01', '2019-12-31'), ('2020-01-01', '2026-11-13'))}
RANGES = {'LON': (8 * 60, 11 * 60), 'ASIA': (0, 8 * 60)}
CLOSE = 18 * 60
TPS = [0.5, 1.0, 1.5, 2.0, 3.0, None]          # neighbour order for the plateau rule ("none" next to 3R)
SLS = ['opp', 'mid']


def load(p):
    if p == 'USDJPY':
        r = lambda f: pd.read_pickle(DUKA + f).rename(columns={'open': 'bo', 'high': 'bh', 'low': 'bl', 'close': 'bc',
                         'open_ask': 'ao', 'high_ask': 'ah', 'low_ask': 'al', 'close_ask': 'ac'})[C]
        a = r('USDJPY_M1L_bidask.pkl'); b = r('USDJPY_M1W_bidask.pkl'); b = b[b.index > a.index[-1]]
        d = pd.concat([a, b])
    else:
        d = pd.concat(pd.read_csv(REPO + f'{p}/' + f, index_col='time_utc', parse_dates=True)
                      for f in sorted(os.listdir(REPO + p)))
        d = d.rename(columns={f'{s}_{k}': f'{s[0]}{k[0]}' for s in ('bid', 'ask') for k in ('open', 'high', 'low', 'close')})[C]
    d = d.sort_index(); d = d[~d.index.duplicated()]
    ny = d.index.tz_localize('UTC').tz_convert('America/New_York').tz_localize(None)
    srv = ny + pd.Timedelta(hours=7)
    d['sday'] = srv.normalize(); d['smin'] = srv.hour * 60 + srv.minute
    return d[d.sday.dt.dayofweek < 5]


def entries(d, rs, re, side='both'):
    """One entry per day (independent of SL/TP). Returns list of dicts with path indices."""
    A = {c: d[c].values for c in C}; sm = d.smin.values; s = d.sday.values
    st = np.flatnonzero(np.r_[True, s[1:] != s[:-1]]); en = np.r_[st[1:], len(s)]
    out = []
    for i0, i1 in zip(st, en):
        m = sm[i0:i1]
        rg = np.flatnonzero((m >= rs) & (m < re)) + i0
        if len(rg) < 0.6 * (re - rs): continue
        tb = np.flatnonzero((m >= re) & (m < CLOSE)) + i0
        if len(tb) == 0: continue
        xb = np.flatnonzero(m >= CLOSE) + i0
        xi, x_open = (xb[0], True) if len(xb) else (i1 - 1, False)
        Hh, Ll = A['bh'][rg].max(), A['bl'][rg].min()
        gl = A['bh'][tb] >= Hh; gs = A['bl'][tb] <= Ll
        if side == 'long': gs[:] = False
        if side == 'short': gl[:] = False
        fl = np.argmax(gl) if gl.any() else 10 ** 9; fs = np.argmax(gs) if gs.any() else 10 ** 9
        if fl == fs == 10 ** 9: continue
        if fl == fs:
            i = tb[fl]; long = abs(A['bo'][i] - Hh) <= abs(A['bo'][i] - Ll)
        else:
            long = fl < fs; i = tb[min(fl, fs)]
        if long: e = max(Hh, A['bo'][i]) + (A['ao'][i] - A['bo'][i])
        else: e = min(Ll, A['bo'][i])
        out.append(dict(day=pd.Timestamp(s[i0]), dir=1 if long else -1, entry=e, H=Hh, L=Ll, ei=i, xi=xi, x_open=x_open,
                        spread=A['ao'][i] - A['bo'][i]))
    return out


def simulate(d, ents, slmode, tp, comm_fn):
    A = {c: d[c].values for c in C}; rows = []
    for t in ents:
        dr, e, ei, xi = t['dir'], t['entry'], t['ei'], t['xi']
        if slmode == 'pct1': sl = e * (1 - 0.01 * dr)               # gold_range_1pct: 1 % of the fill price
        else: sl = (t['L'] if dr == 1 else t['H']) if slmode == 'opp' else (t['H'] + t['L']) / 2
        R = abs(e - sl)
        if R <= 0: continue
        tpp = None if tp is None else e + dr * tp * R
        j = np.arange(ei, xi)
        if dr == 1:
            slh = A['bl'][j] <= sl; tph = (A['bh'][j] >= tpp) if tpp is not None else np.zeros(len(j), bool)
        else:
            slh = A['ah'][j] >= sl; tph = (A['al'][j] <= tpp) if tpp is not None else np.zeros(len(j), bool)
        tph[0] = False                                           # entry bar: stop loss only
        a = np.argmax(slh) if slh.any() else 10 ** 9; b = np.argmax(tph) if tph.any() else 10 ** 9
        if a == b == 10 ** 9:
            if t['x_open']: x = A['bo'][xi] if dr == 1 else A['ao'][xi]
            else: x = A['bc'][xi] if dr == 1 else A['ac'][xi]
            why = 'time'
        elif a <= b:
            k = j[a]; why = 'sl'
            x = sl if a == 0 else (min(sl, A['bo'][k]) if dr == 1 else max(sl, A['ao'][k]))
        else:
            k = j[b]; why = 'tp'
            x = max(tpp, A['bo'][k]) if dr == 1 else min(tpp, A['ao'][k])
        pnl = dr * (x - e) - comm_fn(e)
        rows.append((t['day'], dr, e, sl, x, why, R, pnl / R))
    return pd.DataFrame(rows, columns=['day', 'dir', 'entry', 'sl', 'exit', 'why', 'risk', 'R'])


def st(r):
    if len(r) == 0: return dict(trades=0, win=np.nan, pf=np.nan, net_R=0.0, avg_R=np.nan, maxdd_R=np.nan)
    w, l = r[r > 0].sum(), -r[r < 0].sum(); eq = r.cumsum()
    return dict(trades=len(r), win=round(100 * (r > 0).mean(), 1), pf=round(w / l, 3) if l > 0 else np.inf,
                net_R=round(r.sum(), 1), avg_R=round(r.mean(), 3), maxdd_R=round((eq.cummax().clip(lower=0) - eq).max(), 1))


if __name__ == '__main__':
    pd.set_option('display.width', 250); pd.set_option('display.max_columns', 30); pd.set_option('display.max_rows', 300)
    allv, chosen, years = [], [], []
    for p, (pip, IS, OOS) in PAIRS.items():
        d = load(p); print(p, len(d), d.index[0], d.index[-1], flush=True)
        comm = (lambda e: 0.7 * 1e-4) if pip == 1e-4 else (lambda e: 0.007 * e * 1e-2)
        for rn, (rs, re) in RANGES.items():
            if MODE == 'oco': ents = entries(d, rs, re)
            else: ents = sorted(entries(d, rs, re, 'long') + entries(d, rs, re, 'short'), key=lambda t: (t['day'], t['ei']))
            tab = []
            for slm in SLS:
                for tp in TPS:
                    t = simulate(d, ents, slm, tp, comm)
                    t.to_csv(f'{OUT}/trades_{p}_{rn}_{slm}_{tp}.csv', index=False)
                    i = t[(t.day >= IS[0]) & (t.day <= IS[1])].R; o = t[(t.day >= OOS[0]) & (t.day <= OOS[1])].R
                    row = dict(pair=p, range=rn, sl=slm, tp='none' if tp is None else tp)
                    row.update({f'IS_{k}': v for k, v in st(i).items()}); row.update({f'OOS_{k}': v for k, v in st(o).items()})
                    row['_t'] = t; tab.append(row)
            T = pd.DataFrame(tab)
            # plateau score (in-sample only)
            T['plateau'] = np.nan
            for slm in SLS:
                ix = T.index[T.sl == slm].tolist()
                for n, k in enumerate(ix):
                    nb = ix[max(0, n - 1): n + 2]
                    T.loc[k, 'plateau'] = T.loc[nb, 'IS_pf'].replace(np.inf, np.nan).mean()
            T['eligible'] = (T.IS_pf >= 1.10) & (T.IS_net_R > 0)
            el = T[T.eligible]
            if len(el):
                k = el.plateau.idxmax(); c = T.loc[k]
                ok = (c.OOS_pf >= 1.10) and (c.OOS_net_R > 0)
                chosen.append(dict(pair=p, range=rn, sl=c.sl, tp=c.tp, plateau=round(c.plateau, 3),
                                   **{k2: c[k2] for k2 in T.columns if k2.startswith(('IS_', 'OOS_'))}, result='PASS' if ok else 'FAIL'))
                tt = c['_t']; y = tt.groupby(tt.day.dt.year).R.agg(['size', 'sum']).round(1)
                y.columns = ['trades', 'net_R']; y['pair'] = p; y['range'] = rn; years.append(y.reset_index(names='year'))
            else:
                chosen.append(dict(pair=p, range=rn, sl='-', tp='-', result='FAIL (nothing eligible in-sample)'))
            T['chosen'] = False
            if len(el): T.loc[el.plateau.idxmax(), 'chosen'] = True
            allv.append(T.drop(columns='_t'))
            print(T.drop(columns='_t').to_string(index=False), flush=True)
    A = pd.concat(allv); A.to_csv(f'{OUT}/all_variants.csv', index=False)
    Cc = pd.DataFrame(chosen); Cc.to_csv(f'{OUT}/chosen.csv', index=False); print(Cc.to_string(index=False))
    if years: pd.concat(years).to_csv(f'{OUT}/by_year_chosen.csv', index=False)
