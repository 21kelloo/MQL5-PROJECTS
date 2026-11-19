"""Build MNQ continuous 1m trade bars, additive back-adjusted at same-minute prices (SPEC.md).
Step 1 (no roll windows yet): writes DATA/rolls_pre.csv and exits.  Step 2: writes DATA/MNQ_1m.pkl (UTC index)."""
import sys, os, glob, numpy as np, pandas as pd, databento as db
D = sys.argv[1]
o = pd.concat([db.DBNStore.from_file(f).to_df() for f in sorted(glob.glob(f'{D}/MNQ_ohlcv-1m_*.dbn.zst'))])
o.index = o.index.tz_convert('UTC'); o = o[~o.index.duplicated()].sort_index()
print('trade bars', len(o), o.index[0], o.index[-1])
iid = o.instrument_id.values; roll = np.nonzero(iid[1:] != iid[:-1])[0] + 1
print('rolls', len(roll))
if not os.path.exists(f'{D}/MNQ_v1_rollwindows.pkl'):
    pd.Series(o.index[roll]).to_csv(f'{D}/rolls_pre.csv', index=False); print('step 1 done'); sys.exit()
V = pd.read_pickle(f'{D}/MNQ_v1_rollwindows.pkl'); V.index = V.index.tz_convert('UTC')
add = np.zeros(len(o)); R = []; nfb = 0
for i in roll[::-1]:
    old = o.iloc[:i]; old = old[(old.instrument_id == iid[i - 1]) & (old.index >= o.index[i] - pd.Timedelta(days=4))]
    nw = V[V.instrument_id == iid[i]]; both = old.close.to_frame('o').join(nw.close.rename('n'), how='inner')
    if len(both): d = both.n.iat[-1] - both.o.iat[-1]
    else: d = o.open.iat[i] - o.close.iat[i - 1]; nfb += 1
    add[:i] += d; R.append((o.index[i], d))
print('fallback rolls', nfb, 'diff range', min(r[1] for r in R), '..', max(r[1] for r in R))
out = pd.DataFrame({c: o[c].values + add for c in ('open', 'high', 'low', 'close')}, index=o.index)
out['volume'] = o.volume.values
q = (out[['open', 'high', 'low', 'close']].values * 4); print('prices off the 0.25 grid', int((np.abs(q - np.round(q)) > 1e-6).sum()))
pd.DataFrame(R, columns=['roll', 'diff']).sort_values('roll').to_csv(f'{D}/rolls.csv', index=False)
out.to_pickle(f'{D}/MNQ_1m.pkl'); print('saved', len(out))
