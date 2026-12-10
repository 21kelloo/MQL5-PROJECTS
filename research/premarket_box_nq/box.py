"""Pre-market box breakout (Strategylab reel) - exactly SPEC.md. Engine + all runs -> results/."""
import os, sys, json, time, itertools, numpy as np, pandas as pd
import matplotlib; matplotlib.use('Agg'); import matplotlib.pyplot as plt
H = os.path.dirname(os.path.abspath(__file__)); sys.path[:0] = [f'{H}/../viewer_nq_trend', f'{H}/../_common']
from duka_local import load
import rstats as S
OUT = f'{H}/results'; os.makedirs(OUT, exist_ok=True)
#       tz, box start (local min), session length from box start, flat minute idx (rel. box start)
MK = {'US100': ('America/New_York', 540, 420, 415), 'US500': ('America/New_York', 540, 420, 415),
      'GER40': ('Europe/Berlin', 510, 540, 535)}
CLOSE = {'12:00': 180, '14:00': 300, '15:00': 360, '15:55': 415}   # US close-time variants (idx rel. 09:00)
_D = {}


def prep(sym):
    if sym in _D: return _D[sym]
    tz, a, L, fl = MK[sym]; d = load(sym); d = d[d.index >= '2013-05-22 18:00']
    loc = d.index.tz_localize('UTC').tz_convert(tz).tz_localize(None)
    k = (loc.hour * 60 + loc.minute).values - a; keep = (k >= 0) & (k < L) & (loc.dayofweek < 5)
    dk, kk, lab = d[keep], k[keep], loc[keep].normalize()
    days = np.unique(lab.values); Sd = len(days); row = np.searchsorted(days, lab.values); M = {}
    for c in ['bid_open', 'bid_high', 'bid_low', 'bid_close', 'ask_open', 'ask_high', 'ask_low', 'ask_close']:
        m = np.full((Sd, L), np.nan); m[row, kk] = dk[c].values; M[c] = m
    nbox = np.isfinite(M['bid_close'][:, :30]).sum(1); nday = np.isfinite(M['bid_close'][:, 30:]).sum(1)
    for s in ('bid', 'ask'):
        cf = pd.DataFrame(M[f'{s}_close']).ffill(axis=1).values
        for f in ('open', 'high', 'low'): M[f'{s}_{f}'] = np.where(np.isfinite(M[f'{s}_{f}']), M[f'{s}_{f}'], cf)
        M[f'{s}_close'] = cf
    bh, bl = np.nanmax(M['bid_high'][:, :30], 1), np.nanmin(M['bid_low'][:, :30], 1)
    ok = (nbox >= 25) & (nday >= 0.8 * (L - 30)) & np.isfinite(bh)
    c5 = M['bid_close'][:, 30:90].reshape(Sd, 12, 5)[:, :, 4]          # 12 five-minute closes 09:35..10:30 (or box+5..+60)
    # 15-min SMA50/200 on all bid closes (24h), value of the last 15-min bar closed at/before each signal close
    c15 = d.bid_close.resample('15min', label='left', closed='left').last().dropna()
    s50, s200 = c15.rolling(50).mean(), c15.rolling(200).mean(); ct = (c15.index + pd.Timedelta(minutes=15)).values
    sig_utc = np.array([[(pd.Timestamp(x) + pd.Timedelta(minutes=a + 30 + 5 * (b + 1))) for b in range(12)] for x in days], dtype='datetime64[ns]')
    sig_utc = pd.DatetimeIndex(sig_utc.ravel()).tz_localize(tz, ambiguous='NaT', nonexistent='NaT').tz_convert('UTC').tz_localize(None).values
    ix = np.searchsorted(ct, sig_utc, side='right') - 1
    trend = np.where(ix >= 0, np.sign(s50.values[ix] - s200.values[ix]), 0).reshape(Sd, 12); trend = np.nan_to_num(trend)
    dd = dict(days=pd.to_datetime(days), M=M, bh=bh, bl=bl, ok=ok, c5=c5, trend=trend, fl=fl); _D[sym] = dd
    return dd


def trade(dd, j, b, dr, T, flat, slip, rdist=None):
    M = dd['M']; k = 30 + 5 * (b + 1)
    BO, BH, BL, AO, AH, AL = (M[c][j] for c in ('bid_open', 'bid_high', 'bid_low', 'ask_open', 'ask_high', 'ask_low'))
    if k >= flat: return None
    if dr > 0: e = AO[k] + slip; stop = dd['bl'][j] if rdist is None else e - rdist; risk = e - stop; tgt = e + T * risk
    else: e = BO[k] - slip; stop = dd['bh'][j] if rdist is None else e + rdist; risk = stop - e; tgt = e - T * risk
    if not risk > 0: return None
    for i in range(k, flat):
        if dr > 0:
            if BL[i] <= stop: return (min(stop, BO[i]) - slip - e) / risk
            if BH[i] >= tgt: return (max(tgt, BO[i]) - slip - e) / risk
        else:
            if AH[i] >= stop: return (e - max(stop, AO[i]) - slip) / risk
            if AL[i] <= tgt: return (e - min(tgt, AO[i]) - slip) / risk
    x = BO[flat] - slip if dr > 0 else AO[flat] + slip
    return ((x - e) if dr > 0 else (e - x)) / risk


def backtest(sym, filt='first', T=3.0, flat=None, slip=0.5, rand=None):
    dd = prep(sym); flat = flat or dd['fl']; out = []
    for j in np.flatnonzero(dd['ok']):
        c = dd['c5'][j]; up, dn = c > dd['bh'][j], c < dd['bl'][j]; brk = np.flatnonzero(up | dn)
        if len(brk) == 0: continue
        cands = brk if filt == 'first_allowed' else brk[:1]
        for b in cands:
            dr = 1 if up[b] else -1
            if filt != 'none' and dd['trend'][j, b] != dr: continue
            if rand is not None: dr = rand[len(out)] if len(out) < len(rand) else dr
            r = trade(dd, j, b, dr, T, flat, slip)
            if r is not None: out.append((dd['days'][j], j, int(b), dr, r))
            break
    return pd.DataFrame(out, columns=['date', 'j', 'b', 'dir', 'R']), dd['days'][dd['ok']]


if __name__ == '__main__':
    T0 = time.time(); RES = {}
    W = {'OOS 2013-2015': ('2013-01-01', '2016-01-01'), 'H1 2016-2022': ('2016-01-01', '2023-01-01'),
         'H2 2023-2026': ('2023-01-01', '2026-11-01'), 'Author window 2016-2026': ('2016-01-01', '2026-11-01')}
    cut = lambda t, w: t[(t.date >= W[w][0]) & (t.date < W[w][1])]
    dcut = lambda d, w: d[(d >= W[w][0]) & (d < W[w][1])]
    blk = lambda t, d, bt=False: {w: dict(S.summary(cut(t, w)), **({'boot': S.boot(cut(t, w), dcut(d, w))} if bt else {})) for w in W}
    runs = {}
    for nm, f, sl in (('filtered, +1pt/trade (author cost)', 'first', 0.5), ('unfiltered, +1pt/trade', 'none', 0.5),
                      ('filtered, spread only', 'first', 0.0), ('filtered, +1pt/fill', 'first', 1.0), ('filtered, +2pt/fill', 'first', 2.0),
                      ('filtered, first allowed breakout (variant)', 'first_allowed', 0.5)):
        t, d = backtest('US100', f, slip=sl); runs[nm] = t; RES[f'US100 {nm}'] = blk(t, d, bt=(nm.startswith('filtered, +1pt/trade')))
    tF, dF = backtest('US100', 'first', slip=0.5); tF.to_csv(f'{OUT}/trades_US100_filtered.csv', index=False)
    # author's 16 versions
    g = []
    for T, (cn, ci) in itertools.product((2.5, 3.0, 3.5, 4.0), CLOSE.items()):
        t, _ = backtest('US100', 'first', T=T, flat=ci, slip=0.5); g.append(dict(target=T, close=cn, **{w: round(cut(t, w).R.sum(), 1) for w in W}))
    G = pd.DataFrame(g); G.to_csv(f'{OUT}/grid16.csv', index=False)
    RES['grid16'] = {w: dict(positive=int((G[w] > 0).sum()), of=16, worst=G[w].min(), median=G[w].median(), best=G[w].max()) for w in W}
    # other markets
    oth = {}
    for m in ('US500', 'GER40'):
        for f in ('first', 'none'):
            sl = 0.5 if m == 'GER40' else 0.125
            t, d = backtest(m, f, slip=sl); oth[(m, f)] = t; RES[f'{m} {"filtered" if f == "first" else "unfiltered"}, +{2*sl:g}pt/trade'] = blk(t, d)
    # luck: same days/entries, random direction
    dd = prep('US100'); M_ = dd['M']; k_ = lambda b: 30 + 5 * (b + 1)
    rd = [(M_['ask_open'][j, k_(b)] + 0.5 - dd['bl'][j]) if r > 0 else (dd['bh'][j] - M_['bid_open'][j, k_(b)] + 0.5) for j, b, r in zip(tF.j, tF.b, tF.dir)]
    both = np.array([[trade(dd, j, b, s, 3.0, dd['fl'], 0.5, rdist=x) for s in (1, -1)] for j, b, x in zip(tF.j, tF.b, rd)], float)
    luck = {}
    for w in W:
        m = ((tF.date >= W[w][0]) & (tF.date < W[w][1])).values; B = np.nan_to_num(both[m]); real = tF.R.values[m].sum()
        sims = np.where(S.RNG.integers(0, 2, (1000, len(B))) == 0, B[:, 0], B[:, 1]).sum(1)
        luck[w] = dict(real=round(real, 1), rand_median=round(float(np.median(sims)), 1), rand_p95=round(float(np.percentile(sims, 95)), 1),
                       pct_rand_beaten=round(100 * (sims < real).mean(), 1)); luck[w]['_s'] = sims
    RES['luck_random_direction_1000 (mirrored, same stop distance)'] = {w: {k: v for k, v in luck[w].items() if k != '_s'} for w in W}
    RES['yearly_R_filtered'] = S.yearly(tF)['sum'].to_dict(); RES['timing_seconds'] = round(time.time() - T0, 1)
    json.dump(RES, open(f'{OUT}/summary.json', 'w'), indent=1, default=str)
    fig, ax = plt.subplots(3, 1, figsize=(11, 12))
    for nm, c in (('filtered, +1pt/trade (author cost)', '#08519c'), ('unfiltered, +1pt/trade', '#e6550d'), ('filtered, +1pt/fill', '#9ecae1')):
        t = runs[nm]; ax[0].plot(pd.to_datetime(t.date), t.R.cumsum(), label=nm, color=c)
    ax[0].axvspan(pd.Timestamp('2013-05-01'), pd.Timestamp('2016-01-01'), color='grey', alpha=.12, label='before author data (out of sample)')
    ax[0].axhline(0, color='k', lw=.6); ax[0].set_title('US100 pre-market box breakout - cumulative R (Dukascopy bid/ask)'); ax[0].legend()
    ax[1].plot(pd.to_datetime(tF.date), 10_000 * np.cumprod(1 + 0.01 * tF.R.values), color='#08519c'); ax[1].set_yscale('log')
    ax[1].set_title('$10,000 at 1% risk, compounding (filtered, author cost)'); ax[1].axvspan(pd.Timestamp('2013-05-01'), pd.Timestamp('2016-01-01'), color='grey', alpha=.12)
    for (m, f), t in oth.items(): ax[2].plot(pd.to_datetime(t.date), t.R.cumsum(), label=f'{m} {"filtered" if f == "first" else "unfiltered"}')
    ax[2].plot(pd.to_datetime(tF.date), tF.R.cumsum(), color='k', label='US100 filtered'); ax[2].axhline(0, color='k', lw=.6); ax[2].legend()
    ax[2].set_title('Same rules on other indices'); fig.tight_layout(); fig.savefig(f'{OUT}/equity.png', dpi=110)
    fig, ax = plt.subplots(1, 3, figsize=(15, 4))
    for i, w in enumerate(('H1 2016-2022', 'H2 2023-2026')):
        ax[i].hist(luck[w]['_s'], 40, color='#bbb'); ax[i].axvline(luck[w]['real'], color='r', lw=2, label=f"real {luck[w]['real']}R"); ax[i].legend(); ax[i].set_title(f'Random direction x1000 - {w}')
    ax[2].bar(range(16), G['Author window 2016-2026'], color=['#2ca02c' if x > 0 else '#d62728' for x in G['Author window 2016-2026']]); ax[2].set_title('16 versions (target x close), 2016-2026 net R')
    fig.tight_layout(); fig.savefig(f'{OUT}/luck_grid.png', dpi=110)
    keys = ('trades', 'netR', 'win', 'PF', 'avgR', 'medR', 'maxDD_R', 'lose_streak', 'no_new_high_days', 'without_best5pct', 'ret_pct', 'maxDD_pct')
    for k, v in RES.items():
        if isinstance(v, dict) and 'H1 2016-2022' in v and 'netR' in v['H1 2016-2022']:
            if not k.startswith('US100'): continue
            print('##', k); [print('   ', w, {x: (float(v[w].get(x)) if v[w].get(x) is not None else None) for x in keys}) for w in W]
            if 'boot' in v['H1 2016-2022']: [print('    boot', w, v[w]['boot']) for w in W]
    print(json.dumps({k: RES[k] for k in ('grid16', 'luck_random_direction_1000 (mirrored, same stop distance)', 'timing_seconds')}, indent=1, default=str))
