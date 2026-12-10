"""SPEC.md: Turnaround Tuesday (GER40), IBS (US100/US500: card vs SAPSAN), ATR Candle (XAUUSD H1: SAPSAN = card)."""
import json, numpy as np, pandas as pd
S0, S1 = '2016-01-01', '2026-10-31'
def load(sym):
    d = pd.read_pickle(f'D:/duka_cache/{sym}_M1.pkl'); return d[(d.index >= '2015-01-01') & (d.index < S1)]
def stats(r, dates):
    r = np.asarray(r, float); dates = pd.to_datetime(pd.Series(dates)).reset_index(drop=True)
    if not len(r): return dict(trades=0)
    gp, gl = r[r > 0].sum(), -r[r < 0].sum(); c = np.r_[0, np.cumsum(r)]
    y = pd.Series(r).groupby(dates.dt.year.values).sum()
    h1 = r[(dates < '2021-01-01').values].sum(); h2 = r[(dates >= '2021-01-01').values].sum()
    return dict(trades=len(r), net=round(r.sum(), 2), PF=round(gp / gl, 3) if gl else None, win=round(100 * (r > 0).mean(), 1), avg=round(r.mean(), 4),
                maxDD=round(float((np.maximum.accumulate(c) - c).max()), 2), h2016_20=round(h1, 2), h2021_26=round(h2, 2),
                yrs_pos=f'{int((y > 0).sum())}/{len(y)}', yearly={int(k): round(v, 2) for k, v in y.items()},
                PASS=bool(h1 > 0 and h2 > 0 and gl and gp / gl > 1.1 and (y > 0).sum() >= 7))
OUT = {}

# ---------------- 1. Turnaround Tuesday, GER40
d = load('GER40'); loc = d.index.tz_localize('UTC').tz_convert('Europe/Berlin'); lt = loc.tz_localize(None)
m = (lt.hour == 17) & (lt.minute <= 29) & (lt.minute >= 15)
x = d[m].copy(); x['day'] = lt[m].normalize(); x = x.groupby('day').last()          # last bar 17:15..17:29 = Xetra close
x['sma40'] = x.bid_close.rolling(40).mean(); x['prev'] = x.bid_close.shift(1); x['dow'] = x.index.dayofweek
x['atr'] = (d.bid_high.groupby(lt.normalize()).max() - d.bid_low.groupby(lt.normalize()).min()).reindex(x.index).rolling(20).mean().shift(1)
tt = {}
for name, cond in (('A_card_below_SMA40', lambda r: r.bid_close < r.sma40), ('B_classic_Monday_down', lambda r: r.bid_close < r.prev),
                   ('C_both', lambda r: (r.bid_close < r.sma40) & (r.bid_close < r.prev))):
    mon = x[(x.dow == 0)]; sig = mon[cond(mon)]
    rows = []
    for day, r in sig.iterrows():
        tue = day + pd.Timedelta(days=1)
        if tue not in x.index or day < pd.Timestamp(S0): continue
        e = r.ask_close + 0.5; ex = x.loc[tue, 'bid_close'] - 0.5; pts = ex - e
        rows.append((day, pts, 100 * pts / e, pts / r.atr))
    t = pd.DataFrame(rows, columns=['date', 'pts', 'pct', 'R'])
    tt[name] = dict(points=stats(t.pts, t.date), R_atr=stats(t.R, t.date), pct=stats(t.pct, t.date))
    t.to_csv(f'results/TT_{name}.csv', index=False)
OUT['TT_GER40'] = tt; print('TT done', {k: (v['points']['trades'], v['points']['net'], v['points']['PF'], v['points']['PASS']) for k, v in tt.items()}, flush=True)

# ---------------- 2. IBS, US100 / US500
def ibs_runs(sym):
    d = load(sym); lt = d.index.tz_localize('UTC').tz_convert('America/New_York').tz_localize(None); mins = lt.hour * 60 + lt.minute
    ses = (mins >= 570) & (mins <= 955)
    s = d[ses].copy(); s['day'] = lt[ses].normalize()
    g = s.groupby('day'); D = pd.DataFrame({'h': g.bid_high.max(), 'l': g.bid_low.min(), 'c': g.bid_close.last(), 'a': g.ask_close.last(), 'last': g.apply(lambda z: z.index[-1])})
    lastmin = (lt[ses][s.groupby('day').cumcount(ascending=False).values == 0].hour * 60 + lt[ses][s.groupby('day').cumcount(ascending=False).values == 0].minute)
    D['lastmin'] = lastmin.values; D = D[D.lastmin >= 950]                      # need the 15:50-15:55 bar
    D['ibs'] = (D.c - D.l) / (D.h - D.l).replace(0, np.nan); D['sma200'] = D.c.rolling(200).mean()
    D['atr14'] = pd.concat([D.h - D.l, (D.h - D.c.shift()).abs(), (D.l - D.c.shift()).abs()], axis=1).max(1).rolling(14).mean().shift(1)
    D['atr20'] = (D.h - D.l).rolling(20).mean().shift(1); D['ph'] = D.h.shift(1); D['pl'] = D.l.shift(1)
    D = D[D.index >= '2015-06-01']; days = list(D.index)
    BH, BL = d.bid_high.values, d.bid_low.values; AH, AL = d.ask_high.values, d.ask_low.values; idx = d.index
    def run(card, longonly):
        tr = []; i = 0
        while i < len(days):
            day = days[i]; r = D.loc[day]
            if day < pd.Timestamp(S0) or pd.isna(r.ibs) or pd.isna(r.atr20): i += 1; continue
            side = 0
            if card: side = 1 if r.ibs <= 0.10 else 0
            else:
                if r.ibs <= 0.10 and r.c > r.sma200: side = 1
                elif not longonly and r.ibs >= 0.90 and r.c < r.sma200: side = -1
            if not side: i += 1; continue
            e = (r.a + 0.5) if side > 0 else (r.c - 0.5); stop = e - side * 2 * r.atr14; ex = None; why = ''
            j = i + 1
            while j < len(days):
                q = D.loc[days[j]]
                if not card:   # disaster stop on M1 between the previous decision and this one
                    a0 = np.searchsorted(idx, D.loc[days[j - 1], 'last'], 'right'); a1 = np.searchsorted(idx, q['last'], 'right')
                    hit = np.flatnonzero((BL[a0:a1] <= stop) if side > 0 else (AH[a0:a1] >= stop))
                    if len(hit): ex = stop - side * 0.5; why = 'stop'; break
                if card:
                    if q.ibs >= 0.50: ex = q.c - 0.5; why = 'ibs'; break
                else:
                    held = j - i
                    if side > 0 and (q.ibs >= 0.70 or q.c > q.ph): ex = q.c - 0.5; why = 'ibs/prevH'; break
                    if side < 0 and (q.ibs <= 0.30 or q.c < q.pl): ex = q.a + 0.5; why = 'ibs/prevL'; break
                    if held >= 5: ex = (q.c - 0.5) if side > 0 else (q.a + 0.5); why = 'maxhold'; break
                j += 1
            if ex is None: break
            pts = side * (ex - e); tr.append((day, side, pts, pts / r.atr20, why, j - i)); i = j + 1 if card else j + 1
        return pd.DataFrame(tr, columns=['date', 'side', 'pts', 'R', 'why', 'held'])
    res = {}
    for name, card, lo in (('CARD', True, True), ('SAPSAN_both', False, False), ('SAPSAN_longonly', False, True)):
        t = run(card, lo); t.to_csv(f'results/IBS_{sym}_{name}.csv', index=False)
        res[name] = dict(R=stats(t.R, t.date), points=stats(t.pts, t.date), avg_hold=round(t.held.mean(), 2) if len(t) else None, exits=t.why.value_counts().to_dict())
    return res
for sym in ('US100', 'US500'):
    OUT[f'IBS_{sym}'] = ibs_runs(sym); print('IBS', sym, {k: (v['R']['trades'], v['R']['net'], v['R']['PF'], v['R']['PASS']) for k, v in OUT[f'IBS_{sym}'].items()}, flush=True)

# ---------------- 3. ATR Candle, XAUUSD H1
d = load('XAUUSD'); h = d.resample('1h', label='left', closed='left').agg({'bid_open': 'first', 'bid_high': 'max', 'bid_low': 'min', 'bid_close': 'last'}).dropna()
tr_ = pd.concat([h.bid_high - h.bid_low, (h.bid_high - h.bid_close.shift()).abs(), (h.bid_low - h.bid_close.shift()).abs()], axis=1).max(1)
idx = d.index; BO, AO = d.bid_open.values, d.ask_open.values; BL, BH, AL, AH = d.bid_low.values, d.bid_high.values, d.ask_low.values, d.ask_high.values
ac = {}
for per in (200, 14, 50):
    atr = tr_.rolling(per).mean().shift(1); rng_ = h.bid_high - h.bid_low; z = 0.25 * rng_
    lo = (rng_ > 2.5 * atr) & (h.bid_close >= h.bid_high - z); sh = (rng_ > 2.5 * atr) & (h.bid_close <= h.bid_low + z)
    sig = pd.concat([pd.Series(1, h.index[lo]), pd.Series(-1, h.index[sh])]).sort_index(); sig = sig[(sig.index >= S0)]
    rows = []; open_until = []
    for t0, side in sig.items():
        k = np.searchsorted(idx, t0 + pd.Timedelta(hours=1))
        if k >= len(idx): continue
        tk = idx[k]; open_until = [u for u in open_until if u > tk]
        if len(open_until) >= 3: continue
        cl = h.loc[t0, 'bid_close']; sl = cl * (1 - side * 0.005); tp = cl * (1 + side * 0.035)
        e = (AO[k] + 0.10) if side > 0 else (BO[k] - 0.10); R1 = cl * 0.005
        if side > 0: hs = np.flatnonzero(BL[k:] <= sl); ht = np.flatnonzero(BH[k:] >= tp)
        else: hs = np.flatnonzero(AH[k:] >= sl); ht = np.flatnonzero(AL[k:] <= tp)
        a = hs[0] if len(hs) else 10**12; b = ht[0] if len(ht) else 10**12
        if a == b == 10**12: continue
        if a <= b: ex = sl - side * 0.10; j = k + a; why = 'SL'
        else: ex = tp; j = k + b; why = 'TP'
        open_until.append(idx[j]); rows.append((t0, side, side * (ex - e) / R1, why, (idx[j] - tk).total_seconds() / 3600))
    t = pd.DataFrame(rows, columns=['date', 'side', 'R', 'why', 'hours']); t.to_csv(f'results/AC_ATR{per}.csv', index=False)
    ac[f'ATR{per}' + (' (SAPSAN = card)' if per == 200 else ' (ambiguity check)')] = dict(R=stats(t.R, t.date), exits=t.why.value_counts().to_dict(), longs=int((t.side > 0).sum()), shorts=int((t.side < 0).sum()))
OUT['AC_XAUUSD_H1'] = ac; print('AC', {k: (v['R']['trades'], v['R']['net'], v['R']['PF'], v['R']['PASS']) for k, v in ac.items()}, flush=True)
json.dump(OUT, open('results/summary.json', 'w'), indent=1, default=str); print('ALL_DONE')
