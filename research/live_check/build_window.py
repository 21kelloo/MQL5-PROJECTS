"""Rebuild a recent Dukascopy M1 BID+ASK window for the live check: repo CSVs (2025-03-01 .. 2026-10-30) + raw .bi5
files from duka_fetch.py for 2026-11-01 .. END_DAY, decoded with duka_build.py. Saves <DUKA>/<SYM>_M1W_bidask.pkl (UTC).
Usage: END_DAY=2026-11-14 python3 build_window.py REPO_ROOT SYM ..."""
import os, sys, pandas as pd
root = sys.argv[1]
os.environ.setdefault('M1_FROM', '2026-11-01')
sys.path.insert(0, f'{root}/data/dukascopy/scripts'); import duka_build as DB
for sym in sys.argv[2:]:
    parts = []
    for y in (2025, 2026):
        c = pd.read_csv(f'{root}/data/dukascopy/M1/{sym}/{sym}_M1_bidask_{y}.csv.gz', parse_dates=['time_utc'], index_col='time_utc')
        parts.append(c[c.index >= '2025-03-01'])
    old = pd.concat(parts).rename(columns={'bid_open': 'open', 'bid_high': 'high', 'bid_low': 'low', 'bid_close': 'close',
                                           'bid_volume': 'volume', 'ask_open': 'open_ask', 'ask_high': 'high_ask',
                                           'ask_low': 'low_ask', 'ask_close': 'close_ask', 'ask_volume': 'volume_ask'})
    new = DB.build(sym, 'M1')                                   # writes <SYM>_M1_bidask_from2026-11-01.pkl too
    df = pd.concat([old, new[old.columns]]); df = df[~df.index.duplicated()].sort_index()
    df.to_pickle(f'{DB.D}{sym}_M1W_bidask.pkl')
    print(sym, len(df), df.index[0], df.index[-1], 'gap between parts:', new.index[0] - old.index[-1], flush=True)
