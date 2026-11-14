"""Live (Vantage demo, SAPSAN _v4 comments) vs Dukascopy bid/ask backtest, trade by trade.
Usage: python3 live_vs_bt.py POSITIONS_PKL BACKTEST_DIR_OR_GLOB FROM TO OUT_CSV
Live R = profit / risk money written in the order comment (r=...). Match = same strategy, same direction, backtest
open within 90 minutes of the live open."""
import sys, glob, re, numpy as np, pandas as pd
pos, bt_glob, a, b, out = sys.argv[1:6]
p = pd.read_pickle(pos)
p['strat'] = p.comment.str.extract(r'^([A-Z]{2,3})_v4')[0]
p['r'] = pd.to_numeric(p.comment.str.extract(r'r=([0-9.]+)')[0], errors='coerce')
p = p[p.strat.notna() & (p.open >= a) & (p.open < b)].copy()
p.loc[(p.strat == 'IB') & (p.sym == 'NAS100'), 'strat'] = 'IB_NAS'
p.loc[(p.strat == 'IB') & (p.sym == 'SP500'), 'strat'] = 'IB_US500'
p['dir'] = np.where(p.type == 'buy', 1, -1)
p['liveR'] = (p.profit + p.comm.fillna(0) + p.swap.fillna(0)) / p.r
bt = pd.concat([pd.read_csv(f, parse_dates=['open', 'close']) for f in glob.glob(bt_glob)], ignore_index=True)
bt = bt[(bt.open >= pd.Timestamp(a) - pd.Timedelta(days=1)) & (bt.open < pd.Timestamp(b) + pd.Timedelta(days=1))]
rows = []; used = set()
for i, t in p.sort_values('open').iterrows():
    c = bt[(bt.strat == t.strat) & (bt.dir == t.dir) & ((bt.open - t.open).abs() <= pd.Timedelta(minutes=90))]
    c = c[~c.index.isin(used)]
    if len(c):
        j = (c.open - t.open).abs().idxmin(); used.add(j); m = bt.loc[j]
        rows.append(dict(strat=t.strat, dir=t.dir, live_open=t.open, bt_open=m.open, live_entry=t.price, bt_entry=round(m.entry, 3),
                         live_close=t.close, bt_close=m.close, live_R=round(t.liveR, 2), bt_R=round(m.R, 2), match='both'))
    else:
        rows.append(dict(strat=t.strat, dir=t.dir, live_open=t.open, live_entry=t.price, live_close=t.close, live_R=round(t.liveR, 2), match='live only'))
lo = bt[(bt.open >= a) & (bt.open < b) & ~bt.index.isin(used) & bt.strat.isin(p.strat.unique().tolist() + ['IB_NAS', 'IB_US500'])]
for j, m in lo.iterrows():
    rows.append(dict(strat=m.strat, dir=m.dir, bt_open=m.open, bt_entry=round(m.entry, 3), bt_close=m.close, bt_R=round(m.R, 2), match='backtest only'))
X = pd.DataFrame(rows).sort_values(['strat', 'live_open']); X.to_csv(out, index=False)
pd.set_option('display.width', 250); pd.set_option('display.max_rows', 300)
print(X.to_string(index=False))
s = X.groupby('strat').agg(live_trades=('live_R', 'count'), bt_trades=('bt_R', 'count'), both=('match', lambda m: (m == 'both').sum()),
                           live_R=('live_R', 'sum'), bt_R=('bt_R', 'sum')).round(2)
print('\n', s.to_string()); print('\nTOTAL live %.2f R, backtest %.2f R' % (X.live_R.sum(), X.bt_R.sum()))
