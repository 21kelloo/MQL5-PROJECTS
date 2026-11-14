"""Daily profit lock for SAPSAN 1.20 + LH 2.5X (rules: SPEC.md). Existing trades, valued minute by minute on Dukascopy
M1 BID/ASK closes. Usage: python3 profit_lock.py REPO_ROOT OUTDIR"""
import os, sys, ast, types, glob, numpy as np, pandas as pd
from numba import njit
root, out = sys.argv[1], sys.argv[2]; os.makedirs(out, exist_ok=True)
sys.path.insert(0, f'{root}/research/sapsan_bidask/code'); import ba_sims as B
W = {'RJ': 1, 'RG': 0.5, 'AC': 0.5, 'DC': 1, 'GS': 0.5, 'IB_NAS': 1.5, 'IB_US500': 1.5, 'NO': 1, 'VB': 1, 'RB': 1, 'NM': 0.5}
SYMS = ['XAUUSD', 'US100', 'US500', 'USDJPY', 'GER40']
T0, T1 = pd.Timestamp('2013-10-01'), pd.Timestamp('2026-10-31')
N = int((T1 - T0).total_seconds() // 60)

# ---- prices on a full minute grid (server time), forward-filled
PB = np.full((5, N), np.nan, np.float32); PA = np.full((5, N), np.nan, np.float32)
for j, s in enumerate(SYMS):
    d = B.load(s, 'M1A' if s == 'US100' else 'M1L')
    d = d[(d.index >= T0) & (d.index < T1)]
    idx = ((d.index - T0).total_seconds() // 60).astype(np.int64)
    b = np.full(N, np.nan); a = np.full(N, np.nan); b[idx] = d.close.values; a[idx] = d.close_ask.values
    PB[j] = pd.Series(b).ffill().values; PA[j] = pd.Series(a).ffill().values
    print(s, len(d), flush=True)

# ---- trades
s = pd.concat([pd.read_csv(f, parse_dates=['open', 'close']) for f in glob.glob(f'{root}/research/sapsan_bidask/results_2013/trades_m1l_*.csv')], ignore_index=True)
s = s[s.strat.isin(W)].copy(); s['w'] = s.strat.map(W); s['rd'] = s.risk; s['ent'] = s.entry
l = pd.read_csv(f'{root}/research/goldx9_presets/results/trades_MINE+CAP.csv.gz', parse_dates=['open', 'close'])
P = pd.read_csv(f'{root}/research/goldx9_presets/results/presets_used.csv', index_col=0)
l['sym'] = 'XAUUSD'; l['w'] = l.risk * 2.5; l['rd'] = l.strat.map(P.SL.astype(float)) / 100 * l.ref; l['ent'] = l.fill
x = pd.concat([s[['open', 'close', 'dir', 'ent', 'rd', 'w', 'R', 'sym']], l[['open', 'close', 'dir', 'ent', 'rd', 'w', 'R', 'sym']]], ignore_index=True)
x = x[(x.open >= T0) & (x.close < T1)].sort_values('open').reset_index(drop=True)
oi = ((x.open - T0).dt.total_seconds() // 60).astype(np.int64).values
ci = ((x.close - T0).dt.total_seconds() // 60).astype(np.int64).values
sy = x.sym.map({k: i for i, k in enumerate(SYMS)}).values.astype(np.int64)
print('trades', len(x), flush=True)


@njit(cache=True)
def run(PB, PA, oi, ci, sy, dr, en, rd, w, R, X):
    n = PB.shape[1]; nt = len(oi)
    openl = np.zeros(nt, np.int64); no = 0                      # open trade indices
    realized = 0.0; daystart = 0.0; peak = 0.0; locked = False
    nd = n // 1440 + 1; dayres = np.zeros(nd); nlock = 0; given = 0.0; skipped = 0
    k = 0
    for t in range(n):
        if t % 1440 == 0:
            E0 = realized
            for q in range(no):
                j = openl[q]; px = PB[sy[j], t - 1] if dr[j] > 0 else PA[sy[j], t - 1]
                E0 += w[j] * dr[j] * (px - en[j]) / rd[j]
            if t > 0: dayres[t // 1440 - 1] = E0 - daystart
            daystart = E0; peak = 0.0; locked = False
        while k < nt and oi[k] == t:
            if locked: skipped += 1
            else: openl[no] = k; no += 1
            k += 1
        # natural closes in this minute
        q = 0
        while q < no:
            j = openl[q]
            if ci[j] <= t:
                realized += w[j] * R[j]; openl[q] = openl[no - 1]; no -= 1
            else: q += 1
        fl = 0.0
        for q in range(no):
            j = openl[q]; px = PB[sy[j], t] if dr[j] > 0 else PA[sy[j], t]
            fl += w[j] * dr[j] * (px - en[j]) / rd[j]
        pl = realized + fl - daystart
        if pl > peak: peak = pl
        if (not locked) and peak >= X and pl <= peak / 2.0:
            locked = True; nlock += 1
            for q in range(no):
                j = openl[q]; px = PB[sy[j], t] if dr[j] > 0 else PA[sy[j], t]
                v = w[j] * dr[j] * (px - en[j]) / rd[j]; realized += v; given += w[j] * R[j] - v
            no = 0
    return dayres, nlock, given, skipped


args = (PB, PA, oi, ci, sy, x.dir.values.astype(np.float64), x.ent.values.astype(np.float64), x.rd.values.astype(np.float64),
        x.w.values.astype(np.float64), x.R.values.astype(np.float64))
days = pd.date_range(T0, periods=N // 1440 + 1, freq='D')


def funcs(path, names):
    ns = {'np': np, 'pd': pd}
    for node in ast.parse(open(path).read()).body:
        if isinstance(node, ast.FunctionDef) and node.name in names: exec(compile(ast.Module([node], []), path, 'exec'), ns)
    return types.SimpleNamespace(**{k: ns[k] for k in names})
PR = funcs(f'{root}/research/goldx9_presets/passrate/passrate.py', ['challenge', 'funded'])

rows = []; series = {}
for name, X in (('no lock', 1e18), ('LOCK 3R', 3.0), ('LOCK 5R', 5.0), ('LOCK 8R', 8.0)):
    dres, nl, gv, sk = run(*args, X)
    d = pd.Series(dres, index=days).loc['2013-10-01':'2026-10-30']
    bd = d[d.index.dayofweek < 5]; series[name] = bd
    act = (bd != 0).values
    starts = [i for i, t in enumerate(bd.index) if t.dayofweek == 0 and t <= pd.Timestamp('2025-10-30')]
    ch = np.array([PR.challenge(bd.values, act, i, 0.75)[0] for i in starts])
    fu = np.mean([PR.funded(bd.values, i, 0.25) for i in starts]) * 100
    for per, a, b in (('2013-10..2019', '2013-10-01', '2019-12-31'), ('2020..2026-10', '2020-01-01', '2026-10-30'), ('all', '2013-10-01', '2026-10-30')):
        q = bd[a:b]; e = q.cumsum(); yrs = (q.index[-1] - q.index[0]).days / 365.25
        rows.append(dict(variant=name, period=per, R_yr=round(q.sum() / yrs, 1), maxDD_R=round(float((e.cummax() - e).max()), 1),
                         worst_day=round(q.min(), 1), days_le_m5R=int((q <= -5).sum()),
                         locks=nl if per == 'all' else '', R_given_up_on_closed_trades=round(gv, 1) if per == 'all' else '',
                         trades_skipped=sk if per == 'all' else '',
                         pass_0p75=round((ch == 'pass').mean() * 100, 1) if per == 'all' else '',
                         funded_12m_0p25=round(fu, 1) if per == 'all' else ''))
    print(rows[-1], flush=True)
T = pd.DataFrame(rows); T.to_csv(f'{out}/summary.csv', index=False); pd.set_option('display.width', 250); print(T.to_string(index=False))
pd.DataFrame(series).to_csv(f'{out}/daily_R.csv')
base = T[T.variant == 'no lock'].set_index('period')
for v in ('LOCK 3R', 'LOCK 5R', 'LOCK 8R'):
    t = T[T.variant == v].set_index('period')
    ok = all(t.at[p, 'R_yr'] >= base.at[p, 'R_yr'] and t.at[p, 'maxDD_R'] <= base.at[p, 'maxDD_R'] for p in ('2013-10..2019', '2020..2026-10'))
    print(v, 'PASS' if ok else 'fail')
