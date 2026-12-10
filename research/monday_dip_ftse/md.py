"""Monday dip (Strategylab reel) - exactly SPEC.md. Hourly bid/ask. Engine + all runs -> results/."""
import os, sys, json, time, itertools, numpy as np, pandas as pd
import matplotlib; matplotlib.use('Agg'); import matplotlib.pyplot as plt
H = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, f'{H}/../_common'); import rstats as S
OUT = f'{H}/results'; os.makedirs(OUT, exist_ok=True); REPO = os.path.abspath(f'{H}/../..')
TZ = {'UK100': 'Europe/London', 'GER40': 'Europe/Berlin', 'US500': 'America/New_York', 'US100': 'America/New_York', 'US30': 'America/New_York'}
BASE = dict(rsi1=40, rsi2=35, far=2.0, m1=2.5, m2=2.0, tgt=2.0, hold=24)
_D = {}


def prep(sym):
    if sym in _D: return _D[sym]
    p = f'D:/duka_cache/{sym}_H1.pkl'
    d = pd.read_pickle(p) if os.path.exists(p) else pd.read_csv(f'{REPO}/data/dukascopy/H1/{sym}_H1_bidask.csv.gz', index_col='time_utc', parse_dates=True)
    if d.index.tz is not None: d.index = d.index.tz_convert('UTC').tz_localize(None)
    d = d[d.index >= '2012-10-01'].sort_index()
    if 'bid_open' not in d.columns:
        d.columns = ['bid_open', 'bid_high', 'bid_low', 'bid_close', 'bid_volume', 'ask_open', 'ask_high', 'ask_low', 'ask_close', 'ask_volume']
    c = d.bid_close; dlt = c.diff()
    up, dn = dlt.clip(lower=0).ewm(alpha=1 / 14, adjust=False).mean(), (-dlt.clip(upper=0)).ewm(alpha=1 / 14, adjust=False).mean()
    rsi = 100 - 100 / (1 + up / dn)
    tr = pd.concat([d.bid_high - d.bid_low, (d.bid_high - c.shift()).abs(), (d.bid_low - c.shift()).abs()], axis=1).max(axis=1)
    atr = tr.ewm(alpha=1 / 14, adjust=False).mean(); sma = c.rolling(40).mean()
    loc = d.index.tz_localize('UTC').tz_convert(TZ[sym]).tz_localize(None); ld = loc.normalize()
    last = c.groupby(ld).last(); prevclose = pd.Series(last.shift(1).reindex(ld).values, index=d.index)
    dd = dict(t=d.index.values, wd=loc.dayofweek.values, date=ld.values, c=c.values, rsi=rsi.values, atr=atr.values, sma=sma.values,
              weak=(c < prevclose).values, BO=d.bid_open.values, BH=d.bid_high.values, BL=d.bid_low.values, AO=d.ask_open.values, n=len(d))
    dd['out'] = {}; _D[sym] = dd
    return dd


def outcomes(dd, m, tgt=2.0, hold=24, slip=0.0):
    """R and exit index for a long entered at bar i+1 open after a signal on bar i, stop m*ATR(i), target tgt*R."""
    key = (m, tgt, hold, slip)
    if key in dd['out']: return dd['out'][key]
    n = dd['n']; t = dd['t']; R = np.full(n, np.nan); X = np.full(n, -1)
    BO, BH, BL, AO, atr = dd['BO'], dd['BH'], dd['BL'], dd['AO'], dd['atr']
    lim = np.searchsorted(t, t + np.timedelta64(hold, 'h'), side='left')     # first bar index with time >= entry+24h (entry = i+1)
    for i in range(30, n - 2):
        k = i + 1; e = AO[k] + slip; a = atr[i]
        if not (a > 0): continue
        stop = e - m * a; r = e - stop; tg = e + tgt * r; L = min(np.searchsorted(t, t[k] + np.timedelta64(hold, 'h'), side='left'), n - 1)
        res = None
        for q in range(k, L):
            if BL[q] <= stop: res = (min(stop, BO[q]) - slip - e) / r; break
            if BH[q] >= tg: res = (max(tg, BO[q]) - slip - e) / r; break
        if res is None: res = (BO[L] - slip - e) / r; q = L
        R[i], X[i] = res, q
    dd['out'][key] = (R, X); return R, X


def signals(dd, P, rule, weekday=0):
    if rule == 1: return (dd['wd'] == weekday) & dd['weak'] & (dd['rsi'] < P['rsi1'])
    return (dd['c'] < dd['sma'] - P['far'] * dd['atr']) & (dd['rsi'] < P['rsi2'])


def backtest(sym, P=None, rules=(1, 2), slip=0.0, weekday=0):
    P = dict(BASE, **(P or {})); dd = prep(sym); rows = []
    for rule in rules:
        sig = signals(dd, P, rule, weekday); R, X = outcomes(dd, P['m1'] if rule == 1 else P['m2'], P['tgt'], P['hold'], slip); free = -1
        for i in np.flatnonzero(sig & np.isfinite(R)):
            if i + 1 <= free: continue
            rows.append((pd.Timestamp(dd['t'][i + 1]), rule, int(i), R[i])); free = X[i]
    t = pd.DataFrame(rows, columns=['date', 'rule', 'i', 'R']).sort_values('date').reset_index(drop=True)
    return t, pd.DatetimeIndex(np.unique(dd['date']))


if __name__ == '__main__':
    T0 = time.time(); RES = {}; mk = [m for m in ('UK100', 'GER40', 'US500', 'US100', 'US30')
                                    if os.path.exists(f'D:/duka_cache/{m}_H1.pkl') or os.path.exists(f'{REPO}/data/dukascopy/H1/{m}_H1_bidask.csv.gz')]
    W = {'OOS 2013-2016': ('2013-01-01', '2017-01-01'), 'Author 2017-2026': ('2017-01-01', '2026-11-01')}
    cut = lambda t, w: t[(t.date >= W[w][0]) & (t.date < W[w][1])]; dcut = lambda d, w: d[(d >= W[w][0]) & (d < W[w][1])]
    blk = lambda t, d, bt=False: {w: dict(S.summary(cut(t, w), risk=0.0075), **({'boot': S.boot(cut(t, w), dcut(d, w))} if bt and len(cut(t, w)) else {})) for w in W}
    curves = {}
    for m in mk:
        for nm, rules in (('rules 1+2', (1, 2)), ('rule 1 only', (1,)), ('rule 2 only', (2,))):
            for sl, sn in ((0.0, 'spread only'), (1.0, '+1pt/fill')):
                t, d = backtest(m, rules=rules, slip=sl); RES[f'{m} {nm}, {sn}'] = blk(t, d, bt=(nm == 'rules 1+2' and sl == 1.0))
                if nm == 'rules 1+2': curves[(m, sn)] = t
        # Monday special? rule 1 on each weekday (+1pt)
        RES[f'{m} rule 1 by weekday (+1pt), net R 2017-2026'] = {dn: round(cut(backtest(m, rules=(1,), slip=1.0, weekday=k)[0], 'Author 2017-2026').R.sum(), 1)
                                                               for k, dn in enumerate(['Mon', 'Tue', 'Wed', 'Thu', 'Fri'])}
    main = 'UK100' if 'UK100' in mk else mk[0]
    # grid (main market, +1pt)
    g = []
    for r1, r2, far, dm in itertools.product((35, 40, 45), (30, 35, 40), (1.0, 1.5, 2.0, 2.5, 3.0), (-0.5, 0, 0.5)):
        t, _ = backtest(main, P=dict(rsi1=r1, rsi2=r2, far=far, m1=2.5 + dm, m2=2.0 + dm), slip=1.0)
        g.append(dict(rsi1=r1, rsi2=r2, far=far, stop_shift=dm, **{w: round(cut(t, w).R.sum(), 1) for w in W}))
    G = pd.DataFrame(g); G.to_csv(f'{OUT}/grid135_{main}.csv', index=False)
    RES[f'grid135 {main}'] = {w: dict(positive=int((G[w] > 0).sum()), of=len(G), worst=G[w].min(), median=G[w].median(), best=G[w].max()) for w in W}
    # luck: same number of trades per rule at random bars, same exits (+1pt)
    dd = prep(main); tm, dm_ = backtest(main, slip=1.0); luck = {}
    for w in W:
        tw = cut(tm, w); idx = np.flatnonzero((dd['t'] >= np.datetime64(W[w][0])) & (dd['t'] < np.datetime64(W[w][1])))
        if len(tw) == 0 or len(idx) == 0: continue
        sims = np.zeros(1000)
        for rule, m in ((1, BASE['m1']), (2, BASE['m2'])):
            R, _ = outcomes(dd, m, slip=1.0); pool = R[idx]; pool = pool[np.isfinite(pool)]; k = int((tw.rule == rule).sum())
            if k: sims += S.RNG.choice(pool, (1000, k)).sum(1)
        real = tw.R.sum(); luck[w] = dict(real=round(real, 1), rand_median=round(float(np.median(sims)), 1), rand_p95=round(float(np.percentile(sims, 95)), 1),
                                          pct_rand_beaten=round(100 * (sims < real).mean(), 1)); luck[w]['_s'] = sims
    RES[f'luck random entry {main} 1000'] = {w: {k: v for k, v in x.items() if k != '_s'} for w, x in luck.items()}
    RES['yearly_R_main'] = S.yearly(tm)['sum'].to_dict(); RES['markets'] = mk; RES['main'] = main; RES['timing_seconds'] = round(time.time() - T0, 1)
    tm.to_csv(f'{OUT}/trades_{main}_rules12_1pt.csv', index=False)
    json.dump(RES, open(f'{OUT}/summary.json', 'w'), indent=1, default=str)
    fig, ax = plt.subplots(3, 1, figsize=(11, 12))
    for (m, sn), t in curves.items():
        if m == main: ax[0].plot(t.date, t.R.cumsum(), label=f'{m} rules 1+2, {sn}')
    for r, c in ((1, '#e6550d'), (2, '#31a354')):
        x = tm[tm.rule == r]; ax[0].plot(x.date, x.R.cumsum(), color=c, lw=.9, label=f'rule {r} only, +1pt')
    ax[0].axhline(0, color='k', lw=.6); ax[0].legend(); ax[0].set_title(f'{main} Monday dip - cumulative R'); ax[0].axvline(pd.Timestamp('2017-01-01'), color='grey', ls='--')
    ax[1].plot(tm.date, 10_000 * np.cumprod(1 + 0.0075 * tm.R.values)); ax[1].set_title(f'{main}: $10,000 at 0.75% risk per trade (author risk), compounding, +1pt/fill')
    for (m, sn), t in curves.items():
        if sn == '+1pt/fill': ax[2].plot(t.date, t.R.cumsum(), label=m)
    ax[2].axhline(0, color='k', lw=.6); ax[2].legend(); ax[2].set_title('Rules 1+2 on every index, +1pt/fill'); ax[2].axvline(pd.Timestamp('2017-01-01'), color='grey', ls='--')
    fig.tight_layout(); fig.savefig(f'{OUT}/equity.png', dpi=110)
    fig, ax = plt.subplots(1, 2, figsize=(13, 4))
    w = 'Author 2017-2026'
    if w in luck: ax[0].hist(luck[w]['_s'], 40, color='#bbb'); ax[0].axvline(luck[w]['real'], color='r', lw=2, label=f"real {luck[w]['real']}R"); ax[0].legend(); ax[0].set_title(f'Random entry x1000 - {main} {w}')
    ax[1].hist(G[w], 30, color='#6baed6'); ax[1].axvline(0, color='k'); ax[1].set_title(f'135 threshold settings, {main} {w}, net R')
    fig.tight_layout(); fig.savefig(f'{OUT}/luck_grid.png', dpi=110)
    keys = ('trades', 'netR', 'win', 'PF', 'avgR', 'medR', 'maxDD_R', 'lose_streak', 'no_new_high_days', 'without_best5pct', 'ret_pct', 'maxDD_pct')
    for k, v in RES.items():
        if isinstance(v, dict) and 'Author 2017-2026' in v and isinstance(v['Author 2017-2026'], dict) and 'netR' in v['Author 2017-2026'] and '+1pt' in k:
            print('##', k); [print('   ', w, {x: (float(v[w][x]) if x in v[w] else None) for x in keys}) for w in W]
    print({k: RES[k] for k in RES if 'weekday' in k or 'grid' in k or 'luck' in k}); print('timing', RES['timing_seconds'])
