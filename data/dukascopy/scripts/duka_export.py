"""Export the decoded Dukascopy BID+ASK frames (duka_build.py output) to plain CSV.gz for the GitHub data folder.
H1 : data/dukascopy/H1/<SYM>_H1_bidask.csv.gz              (whole history, one file)
M1 : data/dukascopy/M1/<SYM>/<SYM>_M1_bidask_<YYYY>.csv.gz  (one file per year, each well under GitHub's 100 MB limit)
Columns: time_utc, bid_open, bid_high, bid_low, bid_close, bid_volume, ask_open, ask_high, ask_low, ask_close, ask_volume.
Times are UTC bar-open times exactly as Dukascopy serves them. Nothing is filled or adjusted.
Usage: python3 duka_export.py H1|M1 OUTDIR SYM ..."""
import os, sys, pandas as pd
D = '/home/claude/fxresearch/duka/'
COLS = {'open': 'bid_open', 'high': 'bid_high', 'low': 'bid_low', 'close': 'bid_close', 'volume': 'bid_volume',
        'open_ask': 'ask_open', 'high_ask': 'ask_high', 'low_ask': 'ask_low', 'close_ask': 'ask_close',
        'volume_ask': 'ask_volume'}


def write(df, fn):
    out = df[list(COLS)].rename(columns=COLS)
    out.index.name = 'time_utc'
    out.to_csv(fn, float_format='%.10g', compression={'method': 'gzip', 'compresslevel': 9, 'mtime': 0})
    return os.path.getsize(fn) / 1e6


if __name__ == '__main__':
    tf, root = sys.argv[1], sys.argv[2]
    for sym in sys.argv[3:]:
        df = pd.read_pickle(f'{D}{sym}_{tf}_bidask.pkl')
        if tf == 'H1':
            os.makedirs(f'{root}/H1', exist_ok=True)
            print(sym, tf, len(df), f'{write(df, f"{root}/H1/{sym}_H1_bidask.csv.gz"):.1f} MB', flush=True)
        else:
            os.makedirs(f'{root}/M1/{sym}', exist_ok=True)
            for y, g in df.groupby(df.index.year):
                print(sym, tf, y, len(g), f'{write(g, f"{root}/M1/{sym}/{sym}_M1_bidask_{y}.csv.gz"):.1f} MB', flush=True)
