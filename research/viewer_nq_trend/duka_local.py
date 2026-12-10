"""Load Dukascopy M1 bid/ask CSVs from the repo into one DataFrame, cached as pickle (D:/duka_cache)."""
import glob, os, time, pandas as pd
REPO = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))
CACHE = 'D:/duka_cache'


def load(sym):
    p = f'{CACHE}/{sym}_M1.pkl'
    if os.path.exists(p):
        return pd.read_pickle(p)
    fs = sorted(glob.glob(f'{REPO}/data/dukascopy/M1/{sym}/{sym}_M1_bidask_*.csv.gz'))
    d = pd.concat([pd.read_csv(f, index_col='time_utc', parse_dates=True) for f in fs]).sort_index()
    d = d[~d.index.duplicated()]
    if d.index.tz is not None:
        d.index = d.index.tz_convert('UTC').tz_localize(None)
    os.makedirs(CACHE, exist_ok=True); d.to_pickle(p)
    return d


if __name__ == '__main__':
    import sys
    for s in sys.argv[1:]:
        t = time.time(); d = load(s)
        print(f'{s}: {len(d):,} bars {d.index[0]} -> {d.index[-1]}  ({time.time()-t:.1f}s)')
