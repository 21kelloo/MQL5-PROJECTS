"""Backtest engine for the trend-study (see SPEC.md). All results in R."""
import os, numpy as np, pandas as pd

DATA = '/home/claude/fxresearch/data/'
SRC = os.environ.get('FX_SRC', 'github')   # 'github' (single price, fixed costs) or 'duka' (Dukascopy bid/ask)
DUKA = '/home/claude/fxresearch/duka/bars/'
# bid/ask mode: spread comes from the data; this is commission + slippage only (round trip)
EXTRA = {'AUDUSD': 0.00009, 'NZDUSD': 0.00009, 'GBPJPY': 0.009, 'XAUUSD': 0.10, 'US100': 0.5, 'US30': 1.0, 'GER40': 0.5}
COST = {'AUDUSD': 0.00020, 'NZDUSD': 0.00025, 'GBPJPY': 0.030, 'XAUUSD': 0.40, 'US100': 2.0, 'US30': 3.5, 'GER40': 2.0}
SWAP_PER_NIGHT = 0.00008
INDEX = {'US100', 'US30', 'GER40'}

def periods(sym):
    """Original spec splits. With Dukascopy data (longer history) the early years extend 'train', and data after
    the old dataset's end (2023-09-11) forms a separate never-seen 'fresh' period."""
    if sym in INDEX: p = [('train', None, '2017-01-01'), ('valid', '2017-01-01', '2020-01-01'), ('oos', '2020-01-01', '2023-09-12')]
    else:            p = [('train', None, '2015-01-01'), ('valid', '2015-01-01', '2019-01-01'), ('oos', '2019-01-01', '2023-09-12')]
    if SRC == 'duka': p.append(('fresh', '2023-09-12', None))
    else: p[-1] = (p[-1][0], p[-1][1], None)
    return p

# ------------------------------------------------------------------ indicators
def wilder(x, n):
    out = np.full(len(x), np.nan)
    if len(x) < n: return out
    out[n - 1] = np.nanmean(x[:n])
    for i in range(n, len(x)): out[i] = (out[i - 1] * (n - 1) + x[i]) / n
    return out

def prep(sym, tf):
    base = DUKA if SRC == 'duka' else DATA
    b = pd.read_pickle(base + f'{sym}_{tf}.pkl')
    h1 = pd.read_pickle(base + f'{sym}_H1.pkl')
    if 'open_ask' not in h1.columns:
        for c in ('open', 'high', 'low', 'close'): h1[c + '_ask'] = h1[c]
    O, H, L, C = (b[c].values.astype(float) for c in ['open', 'high', 'low', 'close'])
    pc = np.r_[C[0], C[:-1]]
    tr = np.maximum(H - L, np.maximum(abs(H - pc), abs(L - pc)))
    ind = dict(O=O, H=H, L=L, C=C, TR=tr, T=b.index.values,
               ATR=wilder(tr, 14), ATR100=wilder(tr, 100))
    s = pd.Series(C)
    mid = s.rolling(20).mean(); sd = s.rolling(20).std(ddof=0)
    ind['BBU'] = (mid + 2 * sd).values; ind['BBL'] = (mid - 2 * sd).values; ind['BBM'] = mid.values
    bw = ((ind['BBU'] - ind['BBL']) / mid.values)
    # percentile of today's BW within the previous 250 bars (past only)
    bws = pd.Series(bw)
    ind['BWP'] = bws.rolling(251).apply(lambda w: (w[:-1] <= w[-1]).mean() * 100 if not np.isnan(w).any() else np.nan, raw=True).values
    hh14 = pd.Series(H).rolling(14).max().values; ll14 = pd.Series(L).rolling(14).min().values
    trs = pd.Series(tr).rolling(14).sum().values
    with np.errstate(divide='ignore', invalid='ignore'):
        ind['CHOP'] = 100 * np.log10(trs / (hh14 - ll14)) / np.log10(14)
        d = np.abs(np.diff(C, prepend=C[0]))
        for n in (20,):
            ind[f'ER{n}'] = np.abs(C - np.r_[np.full(n, np.nan), C[:-n]]) / pd.Series(d).rolling(n).sum().values
    ind['DH'] = {}; ind['DL'] = {}
    for n in (10, 15, 20, 30, 40, 55, 70):
        ind['DH'][n] = pd.Series(H).rolling(n).max().shift(1).values
        ind['DL'][n] = pd.Series(L).rolling(n).min().shift(1).values
    ind['ROC'] = {n: C / np.r_[np.full(n, np.nan), C[:-n]] - 1 for n in (5, 10, 20)}
    # H1 mapping
    step = np.timedelta64(4, 'h') if tf == 'H4' else np.timedelta64(1, 'D')
    ht = h1.index.values
    st = np.searchsorted(ht, ind['T']); en = np.searchsorted(ht, ind['T'] + step)
    ind['H1'] = (h1.open.values, h1.high.values, h1.low.values, h1.close.values, ht, st, en)
    ind['H1A'] = (h1.open_ask.values, h1.high_ask.values, h1.low_ask.values, h1.close_ask.values)
    return ind

# ------------------------------------------------------------------ signals
def signal(strat, p, x, i, setup):
    """returns (dir, extra) or (0, None). x = indicators. setup = mutable dict for F."""
    C, H, L = x['C'], x['H'], x['L']
    if strat in ('A', 'B', 'D'):
        n = p.get('n', 20 if strat != 'B' else 55)
        dh, dl = x['DH'][n], x['DL'][n]
        d = 0
        if C[i] > dh[i] and C[i - 1] <= dh[i - 1]: d = 1
        elif C[i] < dl[i] and C[i - 1] >= dl[i - 1]: d = -1
        if d == 0: return 0, None
        if strat == 'D':
            if p.get('use_roc', True):
                r = x['ROC'][p.get('roc', 10)][i]
                if not np.isfinite(r) or r * d <= 0: return 0, None
            if p.get('use_chop', True):
                ch = x['CHOP'][i]
                if not np.isfinite(ch) or ch >= p.get('chop', 50): return 0, None
        return d, None
    if strat == 'C':
        pct = p.get('pct', 20); r = x['ROC'][p.get('roc', 10)][i]
        w = x['BWP'][max(0, i - 4):i + 1]
        if not np.isfinite(r) or not np.any(w <= pct): return 0, None
        if C[i] > x['BBU'][i] and C[i - 1] <= x['BBU'][i - 1] and r > 0: return 1, None
        if C[i] < x['BBL'][i] and C[i - 1] >= x['BBL'][i - 1] and r < 0: return -1, None
        return 0, None
    if strat == 'E':
        exp_t, er_t = p.get('exp', 1.2), p.get('er', 0.30)
        def ok(k):
            a, a1, e = x['ATR'][k], x['ATR100'][k], x['ER20'][k]
            return np.isfinite(a1) and np.isfinite(e) and a1 > 0 and a / a1 > exp_t and e > er_t
        if ok(i) and not ok(i - 1):
            d = 1 if C[i] > C[i - 20] else -1
            return d, None
        return 0, None
    if strat == 'F':
        wait, tol = p.get('wait', 10), p.get('tol', 0.25)
        a = x['ATR'][i]
        dh, dl = x['DH'][20], x['DL'][20]
        # retest check on existing setup
        res = (0, None)
        s = setup.get('s')
        if s is not None and i > s['i0']:
            if i - s['i0'] > wait: setup['s'] = None
            else:
                Lv = s['L']
                if s['d'] == 1:
                    if C[i] < Lv - 0.5 * a: setup['s'] = None
                    elif L[i] <= Lv + tol * a and C[i] > Lv: res = (1, Lv); setup['s'] = None
                else:
                    if C[i] > Lv + 0.5 * a: setup['s'] = None
                    elif H[i] >= Lv - tol * a and C[i] < Lv: res = (-1, Lv); setup['s'] = None
        if res[0] == 0:
            if C[i] > dh[i] and C[i - 1] <= dh[i - 1]: setup['s'] = dict(d=1, L=dh[i], i0=i)
            elif C[i] < dl[i] and C[i - 1] >= dl[i - 1]: setup['s'] = dict(d=-1, L=dl[i], i0=i)
        return res
    raise ValueError(strat)

def rule_exit(strat, p, x, i, pos):
    C = x['C']; d = pos['d']
    if strat in ('A', 'D', 'F'):
        m = p.get('xn', 10)
        return (d == 1 and C[i] < x['DL'][m][i]) or (d == -1 and C[i] > x['DH'][m][i])
    if strat == 'B':
        m = p.get('xn', 20)
        return (d == 1 and C[i] < x['DL'][m][i]) or (d == -1 and C[i] > x['DH'][m][i])
    if strat == 'C':
        return (d == 1 and C[i] < x['BBM'][i]) or (d == -1 and C[i] > x['BBM'][i])
    if strat == 'E':
        return (i - pos['i0']) >= p.get('tmax', 50)
    return False

# ------------------------------------------------------------------ backtest
def run(sym, tf, strat, p=None, x=None):
    p = p or {}
    x = x or prep(sym, tf)
    ks, kt = p.get('stop', 2.0), p.get('trail', 3.0)
    O, H, L, C, A, T = x['O'], x['H'], x['L'], x['C'], x['ATR'], x['T']
    hO, hH, hL, hC, hT, st, en = x['H1']
    aO, aH, aL, aC = x['H1A']
    cost = EXTRA[sym] if SRC == 'duka' else COST[sym]
    trades = []; pos = None; pend_in = None; pend_out = False; setup = {}
    warm = 260
    def close(px, t, why, i, sp=0.0):
        nonlocal pos
        nights = int((pd.Timestamp(t).normalize() - pd.Timestamp(pos['t']).normalize()).days)
        swap = nights * SWAP_PER_NIGHT * pos['e']
        gross = (px - pos['e']) * pos['d']
        R = (gross - cost - swap) / pos['risk']
        trades.append((pd.Timestamp(pos['t']), pd.Timestamp(t), pos['d'], pos['e'], px, R, (cost + swap + pos.get('sp', 0.0) + sp) / pos['risk'],
                       pos['mfe'] / pos['risk'], pos['mae'] / pos['risk'], why, nights))
        pos = None
    for i in range(warm, len(C)):
        if st[i] >= en[i]:            # no H1 data inside this bar
            continue
        if pend_out and pos is not None: close(hO[st[i]] if pos['d'] == 1 else aO[st[i]], T[i], 'rule', i, aO[st[i]] - hO[st[i]])
        pend_out = False
        if pend_in is not None and pos is None:
            d, extra, a = pend_in
            e = aO[st[i]] if d == 1 else hO[st[i]]           # buy at ask, sell at bid
            stop = (extra - d * 1.0 * a) if (strat == 'F') else (e - d * ks * a)
            risk = (e - stop) * d
            if risk > 0:
                pos = dict(d=d, e=e, stop=stop, risk=risk, t=T[i], i0=i, ext=e, mfe=0.0, mae=0.0, sp=aO[st[i]] - hO[st[i]])
        pend_in = None
        if pos is not None:
            for k in range(st[i], en[i]):
                o, h, l, c = hO[k], hH[k], hL[k], hC[k]
                d = pos['d']
                if d == 1:
                    if o <= pos['stop']: pos['mae'] = max(pos['mae'], pos['e'] - o); close(o, hT[k], 'stop', i, aO[k] - hO[k]); break
                    up = c >= o
                    if up:   # o-l-h-c
                        pos['mae'] = max(pos['mae'], pos['e'] - l)
                        if l <= pos['stop']: close(pos['stop'], hT[k], 'stop', i, aO[k] - hO[k]); break
                        pos['mfe'] = max(pos['mfe'], h - pos['e'])
                    else:    # o-h-l-c
                        pos['mfe'] = max(pos['mfe'], h - pos['e'])
                        pos['mae'] = max(pos['mae'], pos['e'] - l)
                        if l <= pos['stop']: close(pos['stop'], hT[k], 'stop', i, aO[k] - hO[k]); break
                else:                       # short: stops and excursions on the ASK
                    o, h, l, c = aO[k], aH[k], aL[k], aC[k]
                    if o >= pos['stop']: pos['mae'] = max(pos['mae'], o - pos['e']); close(o, hT[k], 'stop', i, aO[k] - hO[k]); break
                    up = c >= o
                    if not up:  # o-h-l-c
                        pos['mae'] = max(pos['mae'], h - pos['e'])
                        if h >= pos['stop']: close(pos['stop'], hT[k], 'stop', i, aO[k] - hO[k]); break
                        pos['mfe'] = max(pos['mfe'], pos['e'] - l)
                    else:       # o-l-h-c
                        pos['mfe'] = max(pos['mfe'], pos['e'] - l)
                        pos['mae'] = max(pos['mae'], h - pos['e'])
                        if h >= pos['stop']: close(pos['stop'], hT[k], 'stop', i, aO[k] - hO[k]); break
        if pos is not None:
            d = pos['d']
            if not np.isfinite(A[i]): continue
            if d == 1:
                pos['ext'] = max(pos['ext'], H[i]); pos['stop'] = max(pos['stop'], pos['ext'] - kt * A[i])
            else:
                pos['ext'] = min(pos['ext'], L[i]); pos['stop'] = min(pos['stop'], pos['ext'] + kt * A[i])
            if rule_exit(strat, p, x, i, pos): pend_out = True
            if strat == 'F': signal(strat, p, x, i, setup)        # keep setup state moving
            continue
        if not np.isfinite(A[i]): continue
        d, extra = signal(strat, p, x, i, setup)
        if d != 0 and i + 1 < len(C):
            pend_in = (d, extra, A[i])
    if pos is not None: close(hC[-1] if pos['d'] == 1 else aC[-1], T[-1], 'end', len(C) - 1, aC[-1] - hC[-1])
    return pd.DataFrame(trades, columns=['entry_t', 'exit_t', 'dir', 'entry', 'exit', 'R', 'costR', 'mfeR', 'maeR', 'why', 'nights'])

# ------------------------------------------------------------------ metrics
def metrics(t):
    if len(t) == 0: return dict(n=0)
    r = t.R.values; eq = np.cumsum(r); dd = float((np.maximum.accumulate(np.r_[0, eq])[1:] - eq).max())
    w = r[r > 0]; l = r[r <= 0]
    daily = t.groupby(t.exit_t.dt.normalize()).R.sum()
    idx = pd.date_range(daily.index.min(), daily.index.max(), freq='B')
    daily = daily.reindex(idx, fill_value=0.0)
    sh = daily.mean() / daily.std() * np.sqrt(252) if daily.std() > 0 else np.nan
    dn = daily[daily < 0]
    so = daily.mean() / np.sqrt((dn ** 2).sum() / len(daily)) * np.sqrt(252) if len(dn) else np.nan
    cl, mx = 0, 0
    for v in r:
        cl = cl + 1 if v <= 0 else 0; mx = max(mx, cl)
    top = np.sort(r)[::-1]; k = max(1, int(round(len(r) * 0.05)))
    hold = (t.exit_t - t.entry_t).dt.total_seconds() / 3600
    return dict(n=len(r), wins=int((r > 0).sum()), losses=int((r <= 0).sum()), win=round((r > 0).mean() * 100, 1),
                pf=round(w.sum() / -l.sum(), 2) if l.sum() < 0 else np.inf, netR=round(r.sum(), 1), avgR=round(r.mean(), 3),
                ddR=round(dd, 1), sharpe=round(sh, 2), sortino=round(so, 2), recov=round(r.sum() / dd, 2) if dd > 0 else np.nan,
                hold_h=round(hold.mean(), 1), maxCL=mx, avgW=round(w.mean(), 2) if len(w) else 0, avgL=round(l.mean(), 2) if len(l) else 0,
                mfe=round(t.mfeR.mean(), 2), mae=round(t.maeR.mean(), 2), costR=round(t.costR.sum(), 1),
                net_ex_top5pct=round(top[k:].sum(), 1))

def split(t, sym):
    out = {}
    for name, a, b in periods(sym):
        s = t
        if a: s = s[s.entry_t >= a]
        if b: s = s[s.entry_t < b]
        out[name] = s
    return out
