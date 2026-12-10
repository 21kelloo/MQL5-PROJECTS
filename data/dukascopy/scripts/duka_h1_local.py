"""Fetch + decode one Dukascopy market's hourly BID/ASK candles on this PC (same decoding as duka_build.py).
Usage: python duka_h1_local.py SYM CODE FACTOR START(YYYY-MM) END(YYYY-MM). Raw files: D:/duka_cache/raw/, output
D:/duka_cache/<SYM>_H1.pkl and data/dukascopy/H1/<SYM>_H1_bidask.csv.gz. 404 = no data (logged), 429 = back off."""
import os, sys, time, lzma, requests, numpy as np, pandas as pd
sym, code, fac, st, en = sys.argv[1], sys.argv[2], float(sys.argv[3]), sys.argv[4], sys.argv[5]
RAW = 'D:/duka_cache/raw'; os.makedirs(RAW, exist_ok=True)
REPO = os.path.abspath(os.path.join(os.path.dirname(__file__), '..'))
S = requests.Session(); S.headers['User-Agent'] = 'curl/8.5.0'; empty = []


def dec(b, t0):
    if not b: return None
    raw = lzma.decompress(b); n = len(raw) // 24
    if n == 0: return None
    a = np.frombuffer(raw[:n * 24], dtype='>u4').reshape(n, 6); v = np.frombuffer(raw[:n * 24], dtype='>f4').reshape(n, 6)[:, 5]
    t = pd.Timestamp(t0) + pd.to_timedelta(a[:, 0].astype(np.int64), unit='s')
    return pd.DataFrame({'open': a[:, 1] / fac, 'high': a[:, 4] / fac, 'low': a[:, 3] / fac, 'close': a[:, 2] / fac,
                         'volume': v.astype(float)}, index=t)


parts = {'BID': [], 'ASK': []}; pause = 0.4
for p in pd.period_range(st, en, freq='M'):
    for s in ('BID', 'ASK'):
        fn = f'{RAW}/{code}_{p.year}_{p.month:02d}_{s}.bi5'
        if not os.path.exists(fn):
            for k in range(10):
                try:
                    r = S.get(f'https://datafeed.dukascopy.com/datafeed/{code}/{p.year}/{p.month-1:02d}/{s}_candles_hour_1.bi5', timeout=60)
                except requests.RequestException:
                    pause = min(pause * 2, 30); time.sleep(pause); S = requests.Session(); S.headers['User-Agent'] = 'curl/8.5.0'; continue
                if r.status_code == 200: open(fn, 'wb').write(r.content); pause = max(0.4, pause * 0.6); break
                if r.status_code == 404: open(fn, 'wb').close(); break
                pause = min(pause * 2, 30); time.sleep(pause)
            else: raise SystemExit(f'refused: {fn}')
            time.sleep(pause); n_got = globals().get('n_got', 0) + 1; globals()['n_got'] = n_got
            if n_got % 20 == 0: print(f'{n_got} new files, at {p} {s}, pause {pause:.1f}s', flush=True)
        x = dec(open(fn, 'rb').read(), f'{p.year}-{p.month:02d}-01'); parts[s].append(x)
        if x is None: empty.append(f'{p}{s[0]}')
bid = pd.concat([x for x in parts['BID'] if x is not None]); ask = pd.concat([x for x in parts['ASK'] if x is not None])
df = bid.join(ask, rsuffix='_ask', how='inner'); df = df[(df.volume > 0) | (df.volume_ask > 0)]
df = df[~df.index.duplicated()].sort_index()
df.columns = ['bid_open', 'bid_high', 'bid_low', 'bid_close', 'bid_volume', 'ask_open', 'ask_high', 'ask_low', 'ask_close', 'ask_volume']
df.index.name = 'time_utc'; df.to_pickle(f'D:/duka_cache/{sym}_H1.pkl')
df.to_csv(f'{REPO}/H1/{sym}_H1_bidask.csv.gz')
print(sym, len(df), df.index[0], df.index[-1], 'empty files:', empty, 'ask<bid bars:', int((df.ask_close < df.bid_close).sum()))
