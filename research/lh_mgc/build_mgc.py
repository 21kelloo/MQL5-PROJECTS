"""Build MGC M1 BID/ASK bars from Databento ohlcv-1m + bbo-1m (rules: SPEC.md).
Usage: python3 build_mgc.py DATA_DIR   -> DATA_DIR/MGC_M1_bidask.pkl (UTC, same columns as the Dukascopy pickles)"""
import sys, numpy as np, pandas as pd, databento as db
D = sys.argv[1]; TICK = 0.10
o = db.DBNStore.from_file(f'{D}/MGC_ohlcv-1m_2020_2026.dbn.zst').to_df()
q = db.DBNStore.from_file(f'{D}/MGC_bbo-1m_2020_2026.dbn.zst').to_df()
o.index = o.index.tz_convert('UTC').tz_localize(None); o = o[~o.index.duplicated()].sort_index()
print('trade bars', len(o), o.index[0], o.index[-1])

# ---- rolls: ratio back-adjustment
iid = o.instrument_id.values; roll = np.nonzero(iid[1:] != iid[:-1])[0] + 1
fac = np.ones(len(o)); R = []
for i in roll[::-1]:
    r = o.open.iat[i] / o.close.iat[i - 1]; fac[:i] *= r; R.append((o.index[i], round(r, 5)))
print('rolls', len(roll), 'ratio range', round(min(x[1] for x in R), 4), '..', round(max(x[1] for x in R), 4))
for c in ('open', 'high', 'low', 'close'): o[c] = o[c] * fac

# ---- spread: latest bbo known at the bar open, same contract, at least 1 tick
q.index = q.index.tz_convert('UTC').tz_localize(None)
q = q[['instrument_id', 'bid_px_00', 'ask_px_00']].dropna()
q = q[(q.bid_px_00 > 0) & (q.ask_px_00 > q.bid_px_00)].sort_index()
q['spr'] = q.ask_px_00 - q.bid_px_00
m = pd.merge_asof(pd.DataFrame({'t': o.index, 'iid': iid}), q.reset_index().rename(columns={q.index.name or 'index': 'tq'})
                  [['tq', 'instrument_id', 'spr']], left_on='t', right_on='tq', by=None, allow_exact_matches=False)
ok = m.instrument_id.values == iid
spr = np.where(ok, m.spr.values, np.nan)
spr = pd.Series(spr).ffill().fillna(TICK).clip(lower=TICK).values * fac
print('spread median (ticks)', round(np.median(spr / fac) / TICK, 2), 'p90', round(np.percentile(spr / fac, 90) / TICK, 2),
      'bars with no same-contract quote', int((~ok).sum()))
h = spr / 2
out = pd.DataFrame(index=o.index)
for c in ('open', 'high', 'low', 'close'): out[c] = o[c] - h; out[c + '_ask'] = o[c] + h
out['volume'] = o.volume.values; out['volume_ask'] = o.volume.values
out = out[['open', 'high', 'low', 'close', 'volume', 'open_ask', 'high_ask', 'low_ask', 'close_ask', 'volume_ask']]
print('6-monthly median close (back-adjusted):\n', out.close.resample('6MS').median().round(1).to_string())
pd.Series(dict(R)).to_csv(f'{D}/rolls.csv')
out.to_pickle(f'{D}/MGC_M1_bidask.pkl'); print('saved', len(out))
