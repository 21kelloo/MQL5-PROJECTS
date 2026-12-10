"""SPEC Addendum A: IBS grid (exit x SMA200 x stop x direction) on US100 / US500."""
import json, itertools, numpy as np, pandas as pd
S0, S1 = '2016-01-01', '2026-10-31'
def stats(r, dates):
    r = np.asarray(r, float); dates = pd.to_datetime(pd.Series(dates)).reset_index(drop=True)
    if not len(r): return dict(trades=0, net=0, PF=None, maxDD=0, nd=0, worst=0, big=0, h1=0, h2=0, yrs='0/0', PASS=False)
    gp, gl = r[r > 0].sum(), -r[r < 0].sum(); c = np.r_[0, np.cumsum(r)]; dd = float((np.maximum.accumulate(c) - c).max())
    y = pd.Series(r).groupby(dates.dt.year.values).sum(); h1 = r[(dates < '2021-01-01').values].sum(); h2 = r[(dates >= '2021-01-01').values].sum()
    return dict(trades=len(r), net=round(r.sum(), 1), PF=round(gp / gl, 2) if gl else None, maxDD=round(dd, 1), nd=round(r.sum() / dd, 1) if dd else None,
                worst=round(r.min(), 1), big=int((r < -2).sum()), h1=round(h1, 1), h2=round(h2, 1), yrs=f'{int((y > 0).sum())}/{len(y)}',
                yearly={int(k): round(v, 1) for k, v in y.items()}, PASS=bool(h1 > 0 and h2 > 0 and gl and gp / gl > 1.1 and (y > 0).sum() >= 7))
def prep(sym):
    d = pd.read_pickle(f'D:/duka_cache/{sym}_M1.pkl'); d = d[(d.index >= '2015-01-01') & (d.index < S1)]
    lt = d.index.tz_localize('UTC').tz_convert('America/New_York').tz_localize(None); mins = lt.hour * 60 + lt.minute; ses = (mins >= 570) & (mins <= 955)
    s = d[ses].copy(); s['day'] = lt[ses].normalize(); g = s.groupby('day')
    D = pd.DataFrame({'h': g.bid_high.max(), 'l': g.bid_low.min(), 'c': g.bid_close.last(), 'a': g.ask_close.last(), 'last': g.apply(lambda z: z.index[-1])})
    lm = pd.Series(lt[ses], index=s.index).groupby(s.day.values).last(); D['lastmin'] = (lm.dt.hour * 60 + lm.dt.minute).values; D = D[D.lastmin >= 950]
    D['ibs'] = (D.c - D.l) / (D.h - D.l).replace(0, np.nan); D['sma200'] = D.c.rolling(200).mean()
    D['atr14'] = pd.concat([D.h - D.l, (D.h - D.c.shift()).abs(), (D.l - D.c.shift()).abs()], axis=1).max(1).rolling(14).mean().shift(1)
    D['atr20'] = (D.h - D.l).rolling(20).mean().shift(1); D['ph'] = D.h.shift(1); D['pl'] = D.l.shift(1); D = D[D.index >= '2015-06-01']
    return d, D
def run(d, D, exitm, sma, stopk, dirn):
    BL, AH, idx = d.bid_low.values, d.ask_high.values, d.index; days = list(D.index); R = D.to_dict('index'); tr = []; i = 0
    while i < len(days):
        r = R[days[i]]
        if days[i] < pd.Timestamp(S0) or pd.isna(r['ibs']) or pd.isna(r['atr20']) or (sma and pd.isna(r['sma200'])): i += 1; continue
        side = 0
        if dirn != 'short' and r['ibs'] <= 0.10 and (not sma or r['c'] > r['sma200']): side = 1
        elif dirn != 'long' and r['ibs'] >= 0.90 and (not sma or r['c'] < r['sma200']): side = -1
        if not side: i += 1; continue
        e = (r['a'] + 0.5) if side > 0 else (r['c'] - 0.5); stop = e - side * stopk * r['atr14'] if stopk else None; ex = None; why = ''; j = i + 1
        while j < len(days):
            q = R[days[j]]
            if stop is not None:
                a0 = np.searchsorted(idx, R[days[j - 1]]['last'], 'right'); a1 = np.searchsorted(idx, q['last'], 'right')
                hit = np.flatnonzero((BL[a0:a1] <= stop) if side > 0 else (AH[a0:a1] >= stop))
                if len(hit): ex = stop - side * 0.5; why = 'stop'; break
            if exitm == 'CARD':
                if side > 0 and q['ibs'] >= 0.50: ex = q['c'] - 0.5; why = 'ibs'; break
                if side < 0 and q['ibs'] <= 0.50: ex = q['a'] + 0.5; why = 'ibs'; break
            else:
                if side > 0 and (q['ibs'] >= 0.70 or q['c'] > q['ph']): ex = q['c'] - 0.5; why = 'ibs/prev'; break
                if side < 0 and (q['ibs'] <= 0.30 or q['c'] < q['pl']): ex = q['a'] + 0.5; why = 'ibs/prev'; break
                if j - i >= 5: ex = (q['c'] - 0.5) if side > 0 else (q['a'] + 0.5); why = 'maxhold'; break
            j += 1
        if ex is None: break
        pts = side * (ex - e); tr.append((days[i], side, pts, pts / r['atr20'], why, j - i)); i = j + 1
    return pd.DataFrame(tr, columns=['date', 'side', 'pts', 'R', 'why', 'held'])
if __name__ == '__main__':
  OUT = {}
  for sym in ('US100', 'US500'):
      d, D = prep(sym)
      for exitm, sma, stopk, dirn in itertools.product(('CARD', 'SAPSAN'), (False, True), (None, 2, 3, 4), ('long', 'short', 'both')):
          t = run(d, D, exitm, sma, stopk, dirn); k = f'{exitm}|sma{int(sma)}|stop{stopk or 0}|{dirn}'
          OUT.setdefault(k, {})[sym] = dict(stats(t.R, t.date), stops=int((t.why == 'stop').sum()))
      print(sym, 'done', flush=True)
  json.dump(OUT, open('results/ibs_grid.json', 'w'), indent=1); print('ALL_DONE')
