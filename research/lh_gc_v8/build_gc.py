"""Continuous GC M1 bid/ask (SPEC v8). Reads data/databento/GC, writes D:/duka_cache/GC_M1_bidask.pkl (UTC index)."""
import glob, numpy as np, pandas as pd, databento as db
D = 'D:/MQL5-PROJECTS/data/databento/GC'; TICK = 0.10
def load(sym, sch):
    x = pd.concat([db.DBNStore.from_file(f).to_df() for f in sorted(glob.glob(f'{D}/{sym}_{sch}_*.dbn.zst'))])
    x.index = x.index.tz_convert('UTC').tz_localize(None); return x[~x.index.duplicated()].sort_index()
o = load('GC.v.0', 'ohlcv-1m'); v1 = load('GC.v.1', 'ohlcv-1m'); print('front bars', len(o), o.index[0], o.index[-1])
iid = o.instrument_id.values; roll = np.flatnonzero(iid[1:] != iid[:-1]) + 1; fac = np.ones(len(o)); R = []; nfb = 0
for i in roll[::-1]:
    old = o.iloc[max(0, i - 6000):i]; old = old[old.instrument_id == iid[i - 1]]
    nw = v1[v1.instrument_id == iid[i]]; both = old.close.to_frame('o').join(nw.close.rename('n'), how='inner')
    if len(both): r = both.n.iat[-1] / both.o.iat[-1]
    else: r = o.open.iat[i] / o.close.iat[i - 1]; nfb += 1
    fac[:i] *= r; R.append((o.index[i], round(r, 5)))
print('rolls', len(roll), 'fallbacks', nfb, 'ratio range', min(x[1] for x in R), max(x[1] for x in R))
q = load('GC.v.0', 'bbo-1m')[['instrument_id', 'bid_px_00', 'ask_px_00']].dropna()
q = q[(q.bid_px_00 > 0) & (q.ask_px_00 > q.bid_px_00)]; q['spr'] = q.ask_px_00 - q.bid_px_00
m = pd.merge_asof(pd.DataFrame({'t': o.index}), q.rename_axis('tq').reset_index(), left_on='t', right_on='tq', allow_exact_matches=False, tolerance=pd.Timedelta('5min'))
raw_open = o.open.values
ok = (m.instrument_id.values == iid) & (np.abs(m.bid_px_00.values / raw_open - 1) <= 0.005)
spr = pd.Series(np.where(ok, m.spr.values, np.nan)).ffill().fillna(TICK).clip(lower=TICK).values
print('spread ticks median', np.median(spr) / TICK, 'p90', np.percentile(spr, 90) / TICK, 'p99', np.percentile(spr, 99) / TICK, 'no-quote bars', int((~ok).sum()))
h = spr / 2
out = pd.DataFrame({c: o[c].values * fac - h * fac for c in ('open', 'high', 'low', 'close')}, index=o.index)
out['spr'] = spr * fac; out['fac'] = fac; out['volume'] = o.volume.values
print(out.close.resample('YS').median().round(1).to_string())
out.to_pickle('D:/duka_cache/GC_M1_bidask.pkl'); pd.Series(dict(R)).sort_index().to_csv('rolls.csv'); print('saved', len(out))
