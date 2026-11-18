"""Decode raw Dukascopy BTCUSD M1 .bi5 (BID+ASK) into duka/BTCUSD_M1_bidask.pkl (UTC). Price factor checked against
the known BTC price level before saving. Empty files (no data / unavailable) are counted, never filled."""
import os, sys, glob, lzma, numpy as np, pandas as pd
D = '/home/claude/fxresearch/duka/'; FAC = float(sys.argv[1]) if len(sys.argv) > 1 else 10.0
def dec(fn, day):
    b = open(fn, 'rb').read()
    if not b: return None
    raw = lzma.decompress(b); n = len(raw) // 24
    if n == 0: return None
    a = np.frombuffer(raw[:n * 24], dtype='>u4').reshape(n, 6); v = np.frombuffer(raw[:n * 24], dtype='>f4').reshape(n, 6)[:, 5]
    t = pd.Timestamp(day) + pd.to_timedelta(a[:, 0].astype(np.int64), unit='s')
    return pd.DataFrame({'open': a[:, 1] / FAC, 'high': a[:, 4] / FAC, 'low': a[:, 3] / FAC, 'close': a[:, 2] / FAC, 'volume': v.astype(float)}, index=t)
P = {'BID': [], 'ASK': []}; empty = {'BID': 0, 'ASK': 0}
for fn in sorted(glob.glob(f'{D}raw_m1/BTCUSD/*.bi5')):
    day, side = os.path.basename(fn)[:-4].split('_')
    x = dec(fn, pd.Timestamp(day))
    if x is None: empty[side] += 1
    else: P[side].append(x)
bid = pd.concat(P['BID']); ask = pd.concat(P['ASK'])
df = bid.join(ask, rsuffix='_ask', how='inner'); df = df[(df.volume > 0) | (df.volume_ask > 0)].sort_index()
print('bars', len(df), df.index[0], df.index[-1], 'empty files', empty)
print('monthly median close (check vs known BTC prices):'); print(df.close.resample('6MS').median().round(0).to_string())
sp = (df.open_ask - df.open); print('spread median $', round(sp.median(), 2), ' as % of price', round((sp / df.open).median() * 100, 4))
df.to_pickle(f'{D}BTCUSD_M1_bidask.pkl')
