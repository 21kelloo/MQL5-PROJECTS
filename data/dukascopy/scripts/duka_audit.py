"""Audit Dukascopy H1 bid/ask data and build H1/H4/D1 bars on the New-York-close clock.
Also cross-checks the earlier GitHub dataset against Dukascopy hour by hour (provenance test)."""
import pandas as pd, numpy as np, json, sys
DUKA = '/home/claude/fxresearch/duka/'
OUT = DUKA + 'bars/'
GH = '/home/claude/fxresearch/data/'
PIP = {'AUDUSD': 1e-4, 'NZDUSD': 1e-4, 'GBPJPY': 1e-2, 'XAUUSD': 1.0, 'US100': 1.0, 'US30': 1.0, 'GER40': 1.0, 'US500': 1.0, 'USDJPY': 1e-2}
# Data-quality start dates, fixed before any backtest: Dukascopy US100 (and US500) before 2013-05-22 is sparse (118- and 88-day
# holes) with zero spread on every bar, so it is audited but not used. 2013-05-22 is where the old dataset began.
USE_FROM = {'US100': '2013-05-22 18:00', 'US500': '2013-05-22 18:00'}
UNIT = {'AUDUSD': 'pips', 'NZDUSD': 'pips', 'GBPJPY': 'pips', 'XAUUSD': '$', 'US100': 'pts', 'US30': 'pts', 'GER40': 'pts', 'US500': 'pts', 'USDJPY': 'pips'}

def nyclock(idx_utc):
    ny = idx_utc.tz_localize('UTC').tz_convert('America/New_York').tz_localize(None)
    return ny + pd.Timedelta(hours=7)

def main(syms):
    import os; os.makedirs(OUT, exist_ok=True)
    audit = {}
    for sym in syms:
        d = pd.read_pickle(DUKA + f'{sym}_H1_bidask.pkl')
        n0 = len(d)
        dups = int(d.index.duplicated().sum())
        d = d[~d.index.duplicated()].sort_index()
        badb = (d.high < d.low) | (d.open > d.high) | (d.open < d.low) | (d.close > d.high) | (d.close < d.low)
        bada = (d.high_ask < d.low_ask) | (d.open_ask > d.high_ask) | (d.open_ask < d.low_ask)
        sp = (d.open_ask - d.open)
        neg = int((sp < 0).sum())
        dt = d.index.to_series().diff().dt.total_seconds() / 3600
        gaps = dt[dt > 1]
        wk = gaps[(gaps >= 40) & (gaps <= 60)]
        other = gaps.drop(wk.index)
        spp = sp / PIP[sym]
        yearly = spp.groupby(spp.index.year).median().round(2).to_dict()
        k = d[d.index >= USE_FROM[sym]] if sym in USE_FROM else d
        k = k.copy(); k.index = nyclock(k.index); k = k[~k.index.duplicated()]
        aggb = {'open': 'first', 'high': 'max', 'low': 'min', 'close': 'last', 'volume': 'sum'}
        h4 = k[['open', 'high', 'low', 'close', 'volume']].resample('4h').agg(aggb).dropna()
        d1 = k[['open', 'high', 'low', 'close', 'volume']].resample('1D').agg(aggb).dropna()
        h4 = h4[h4.index.dayofweek < 5]; d1 = d1[d1.index.dayofweek < 5]
        k.to_pickle(OUT + f'{sym}_H1.pkl'); h4.to_pickle(OUT + f'{sym}_H4.pkl'); d1.to_pickle(OUT + f'{sym}_D1.pkl')
        # cross-check vs GitHub dataset (GMT hour stamps, same clock after conversion)
        xc = {}
        try:
            g = pd.read_pickle(GH + f'{sym}_H1.pkl')
            j = g[['close']].join(k[['close']], rsuffix='_duka', how='inner')
            diff = (j.close - j.close_duka).abs() / PIP[sym]
            xc = dict(overlap_bars=int(len(j)), median_abs_diff=round(float(diff.median()), 3),
                      p95_abs_diff=round(float(diff.quantile(0.95)), 3), identical_share=round(float((diff < 1e-6).mean() * 100), 1))
        except Exception as e:
            xc = dict(error=str(e))
        audit[sym] = dict(rows=n0, first_utc=str(d.index[0]), last_utc=str(d.index[-1]), duplicates=dups,
                          invalid_bid_ohlc=int(badb.sum()), invalid_ask_ohlc=int(bada.sum()), ask_below_bid=neg,
                          gaps_over_1h_excl_weekend=int(len(other)), largest_gap_h=float(other.max()) if len(other) else 0.0,
                          H4_bars=len(h4), D1_bars=len(d1), spread_unit=UNIT[sym],
                          spread_median=round(float(spp.median()), 2), spread_p95=round(float(spp.quantile(0.95)), 2),
                          spread_median_by_year=yearly, vs_github=xc,
                          used_from_utc=USE_FROM.get(sym, str(d.index[0])))
        print(sym, {kk: v for kk, v in audit[sym].items() if kk != 'spread_median_by_year'}, flush=True)
    old = {}
    try: old = json.load(open(DUKA + 'duka_audit.json'))
    except Exception: pass
    old.update(audit)
    json.dump(old, open(DUKA + 'duka_audit.json', 'w'), indent=1)

if __name__ == '__main__':
    main(sys.argv[1:] or ['AUDUSD', 'NZDUSD', 'GBPJPY', 'XAUUSD', 'US100', 'US30', 'GER40'])
