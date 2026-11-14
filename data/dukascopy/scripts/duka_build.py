"""Decode the raw Dukascopy .bi5 files (from duka_fetch.py) into one BID+ASK frame per market and timeframe (UTC).
H1 -> duka/<SYM>_H1_bidask.pkl ; M1 -> duka/<SYM>_M1_bidask.pkl
Bars with zero volume on both sides (Dukascopy filler bars) are dropped. Reports files that are empty (no data /
unavailable) so gaps are visible, never filled."""
import os, sys, lzma, numpy as np, pandas as pd
D = '/home/claude/fxresearch/duka/'
H1 = {'AUDUSD': ('AUDUSD', 1e5, '2003-08'), 'NZDUSD': ('NZDUSD', 1e5, '2003-08'), 'GBPJPY': ('GBPJPY', 1e3, '2003-08'),
      'XAUUSD': ('XAUUSD', 1e3, '2003-05'), 'US100': ('USATECHIDXUSD', 1e3, '2011-09'), 'US30': ('USA30IDXUSD', 1e3, '2013-09'),
      'GER40': ('DEUIDXEUR', 1e3, '2013-09'), 'US500': ('USA500IDXUSD', 1e3, '2011-09'), 'USDJPY': ('USDJPY', 1e3, '2003-08'),
      'EURUSD': ('EURUSD', 1e5, '2003-08'), 'GBPUSD': ('GBPUSD', 1e5, '2003-08')}
import os as _os
M1_START = _os.environ.get('M1_FROM', '2020-01-01'); END_DAY = _os.environ.get('END_DAY', '2026-10-31'); END_MONTH = END_DAY[:7]


def dec(fn, t0, fac):
    b = open(fn, 'rb').read()
    if not b: return None
    raw = lzma.decompress(b); n = len(raw) // 24
    if n == 0: return None
    a = np.frombuffer(raw[:n * 24], dtype='>u4').reshape(n, 6)
    v = np.frombuffer(raw[:n * 24], dtype='>f4').reshape(n, 6)[:, 5]
    t = pd.Timestamp(t0) + pd.to_timedelta(a[:, 0].astype(np.int64), unit='s')
    return pd.DataFrame({'open': a[:, 1] / fac, 'high': a[:, 4] / fac, 'low': a[:, 3] / fac, 'close': a[:, 2] / fac,
                         'volume': v.astype(float)}, index=t)


def assemble(parts):
    bid = pd.concat([x for x in parts['BID'] if x is not None]); ask = pd.concat([x for x in parts['ASK'] if x is not None])
    df = bid.join(ask, rsuffix='_ask', how='inner')
    df = df[(df.volume > 0) | (df.volume_ask > 0)]
    return df[~df.index.duplicated()].sort_index()


def build(sym, tf):
    code, fac, st = H1[sym]; parts = {'BID': [], 'ASK': []}; empty = []
    if tf == 'H1':
        for p in pd.period_range(st, END_MONTH, freq='M'):
            for s in ('BID', 'ASK'):
                fn = f'{D}raw/{code}_{p.year}_{p.month:02d}_{s}.bi5'
                if not os.path.exists(fn): raise FileNotFoundError(fn)
                x = dec(fn, f'{p.year}-{p.month:02d}-01', fac); parts[s].append(x)
                if x is None: empty.append(f'{p}{s[0]}')
    else:
        for d in pd.date_range(M1_START, END_DAY, freq='D'):
            if d.dayofweek == 5: continue
            for s in ('BID', 'ASK'):
                fn = f'{D}raw_m1/{code}/{d:%Y%m%d}_{s}.bi5'
                if not os.path.exists(fn): raise FileNotFoundError(fn)
                x = dec(fn, d, fac); parts[s].append(x)
                if x is None and d.dayofweek < 5: empty.append(f'{d.date()}{s[0]}')
    df = assemble(parts)
    df.to_pickle(f'{D}{sym}_{tf}_bidask' + ('' if M1_START == '2020-01-01' or tf == 'H1' else '_from' + M1_START) + '.pkl')
    print(sym, tf, len(df), df.index[0], df.index[-1], 'empty weekday files:', len(empty), empty[:12], flush=True)
    return df


if __name__ == '__main__':
    tf = sys.argv[1]
    for sym in sys.argv[2:]:
        build(sym, tf)
