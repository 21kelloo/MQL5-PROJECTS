"""Data audit + H4/D1 construction.
Source: GitHub TheSnowGuru/Stocks-Futures-Financial-Time-series-Tick-Bar-Data, commit 5fa48d39 (2024-09-13).
README: 'All timestamps are in GMT'. Provenance not stated (likely Dukascopy export: index files use Dukascopy
instrument codes) -> labelled UNVERIFIED. Single price series (no separate bid/ask).
Bars: H1 used as the base; H4 and D1 are rebuilt from H1 on a New-York-close clock (day = 17:00 NY -> 17:00 NY,
H4 blocks aligned to 17:00 NY), the standard FX convention, so no Sunday stub candles."""
import pandas as pd, numpy as np, json, sys
SG='/tmp/claude-0/-home-claude/23cfed6d-abb7-5b37-a534-9b5b5a3065a0/scratchpad/gdata/sg/'
FILES={'AUDUSD':'forex/audusd/AUDUSD_H1.csv','NZDUSD':'forex/nzdusd/NZDUSD_H1.csv','GBPJPY':'forex/gbpjpy/GBPJPY_H1.csv',
       'XAUUSD':'commodities/gold/XAUUSD_H1.csv','US100':'indices/nasdaq100/USATECHIDXUSD_H1.csv',
       'US30':'indices/dow30/USA30IDXUSD_H1.csv','GER40':'indices/dax30/DEUIDXEUR_H1.csv'}
OUT='/home/claude/fxresearch/data/'
def load(sym):
    d=pd.read_csv(SG+FILES[sym],sep='\t',header=0,names=['t','open','high','low','close','volume'],parse_dates=['t'])
    return d
def nyclock(idx_gmt):
    """GMT -> 'NY+7' clock (17:00 NY = 00:00), DST-correct via America/New_York."""
    ny=idx_gmt.tz_localize('UTC').tz_convert('America/New_York').tz_localize(None)
    return ny+pd.Timedelta(hours=7)
audit={}
for sym in FILES:
    raw=load(sym); n0=len(raw)
    dups=int(raw.t.duplicated().sum())
    d=raw.drop_duplicates('t').set_index('t').sort_index()
    bad=int(((d.high<d.low)|(d.open>d.high)|(d.open<d.low)|(d.close>d.high)|(d.close<d.low)|(d.low<=0)).sum())
    d=d[(d.high>=d.low)&(d.low>0)]
    # gaps: consecutive bars > 1h apart, excluding normal weekend closure (Fri evening -> Sun evening)
    dt=d.index.to_series().diff().dt.total_seconds()/3600
    gaps=dt[dt>1]
    wk=gaps[(gaps.index.dayofweek.isin([6,0]))&(gaps>=40)&(gaps<=60)]
    other=gaps.drop(wk.index)
    big=other[other>=6]
    k=d.copy(); k.index=nyclock(k.index)
    k=k[~k.index.duplicated()]
    agg={'open':'first','high':'max','low':'min','close':'last','volume':'sum'}
    h4=k.resample('4h').agg(agg).dropna(); d1=k.resample('1D').agg(agg).dropna()
    d1=d1[d1.index.dayofweek<5]; h4=h4[h4.index.dayofweek<5]
    k.to_pickle(OUT+f'{sym}_H1.pkl'); h4.to_pickle(OUT+f'{sym}_H4.pkl'); d1.to_pickle(OUT+f'{sym}_D1.pkl')
    audit[sym]=dict(file=FILES[sym],rows=n0,first=str(d.index[0]),last=str(d.index[-1]),duplicates=dups,invalid_ohlc=bad,
                    gaps_over_1h_excl_weekend=int(len(other)),gaps_6h_plus=int(len(big)),largest_gap_h=float(other.max()) if len(other) else 0,
                    H4_bars=len(h4),D1_bars=len(d1),zero_volume_bars=int((d.volume<=0).sum()))
    print(sym,audit[sym],flush=True)
json.dump(audit,open('/home/claude/fxresearch/results/data_audit.json','w'),indent=1)
