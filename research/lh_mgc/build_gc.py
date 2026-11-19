"""GC copy of build_mgc.py (same rules, SPEC.md 2013-2019 check). Usage: python3 build_gc.py DATA_DIR
Step 1 (no GC_v1_rollwindows.pkl yet): writes rolls_pre.csv and stops. Step 2: builds GC_M1_bidask.pkl."""
import sys, os, glob, numpy as np, pandas as pd, databento as db
D = sys.argv[1]; TICK = 0.10
o = pd.concat([db.DBNStore.from_file(f).to_df() for f in sorted(glob.glob(f'{D}/GC_ohlcv-1m_*.dbn.zst'))])
q = pd.concat([db.DBNStore.from_file(f).to_df() for f in sorted(glob.glob(f'{D}/GC_bbo-1m_*.dbn.zst'))])
q = q[~q.index.duplicated()].sort_index(); print('bbo rows', len(q), q.index[0], q.index[-1])
o.index = o.index.tz_convert('UTC').tz_localize(None); o = o[~o.index.duplicated()].sort_index()
print('trade bars', len(o), o.index[0], o.index[-1])

# ---- rolls: ratio back-adjustment
iid = o.instrument_id.values; roll = np.nonzero(iid[1:] != iid[:-1])[0] + 1
fac = np.ones(len(o)); R = []
if not os.path.exists(f'{D}/GC_v1_rollwindows.pkl'):
    pd.Series(o.index[roll]).to_csv(f'{D}/rolls_pre.csv', index=False); print('rolls found', len(roll), '-> fetch GC.v.1 windows'); sys.exit()
V = pd.read_pickle(f'{D}/GC_v1_rollwindows.pkl'); V.index = V.index.tz_convert('UTC').tz_localize(None)
nfb = 0
for i in roll[::-1]:
    # ratio = new contract / old contract at the same minute (last minute both traded before the roll)
    old = o.iloc[:i]; old = old[(old.instrument_id == iid[i - 1]) & (old.index >= o.index[i] - pd.Timedelta(days=4))]
    nw = V[(V.instrument_id == iid[i])]; both = old.close.to_frame('o').join(nw.close.rename('n'), how='inner')
    if len(both): r = both.n.iat[-1] / both.o.iat[-1]
    else: r = o.open.iat[i] / o.close.iat[i - 1]; nfb += 1
    fac[:i] *= r; R.append((o.index[i], round(r, 5)))
print('rolls using fallback (no same-minute price)', nfb)
print('rolls', len(roll), 'ratio range', round(min(x[1] for x in R), 4), '..', round(max(x[1] for x in R), 4))
for c in ('open', 'high', 'low', 'close'): o[c] = o[c] * fac

# ---- spread: latest bbo known at the bar open, same contract, at least 1 tick
q.index = q.index.tz_convert('UTC').tz_localize(None)
q = q[['instrument_id', 'bid_px_00', 'ask_px_00']].dropna()
q = q[(q.bid_px_00 > 0) & (q.ask_px_00 > q.bid_px_00)].sort_index()
q['spr'] = q.ask_px_00 - q.bid_px_00
m = pd.merge_asof(pd.DataFrame({'t': o.index, 'iid': iid}), q.reset_index().rename(columns={q.index.name or 'index': 'tq'})
                  [['tq', 'instrument_id', 'spr', 'bid_px_00', 'ask_px_00']], left_on='t', right_on='tq', by=None, allow_exact_matches=False)
ok = m.instrument_id.values == iid
# SPEC amendment 4: quote valid only if bid and ask are within 0.5 % of the bar's traded open
bq = m.bid_px_00.values; aq = m.ask_px_00.values; op = o.open.values / fac   # raw (unadjusted) traded open
ok = ok & (np.abs(bq / op - 1) <= 0.005) & (np.abs(aq / op - 1) <= 0.005)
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
pd.Series(dict(R)).sort_index().to_csv(f'{D}/rolls.csv'); pd.Series(fac, index=o.index, name='fac').to_pickle(f'{D}/GC_fac.pkl')
out.to_pickle(f'{D}/GC_M1_bidask.pkl'); print('saved', len(out))
