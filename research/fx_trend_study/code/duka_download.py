"""Download genuine Dukascopy H1 BID and ASK candles straight from the Dukascopy datafeed
(https://datafeed.dukascopy.com/datafeed/<SYM>/<YYYY>/<MM-1>/<SIDE>_candles_hour_1.bi5), decode the LZMA bi5
records (big-endian: uint32 seconds-from-month-start, open, close, low, high as integers, float32 volume),
scale by the instrument's price factor, drop zero-volume filler bars, and save one parquet/pickle per instrument."""
import os, lzma, struct, sys, time, requests, pandas as pd, numpy as np
from concurrent.futures import ThreadPoolExecutor
RAW='/home/claude/fxresearch/duka/raw/'; OUT='/home/claude/fxresearch/duka/'
INST={'AUDUSD':('AUDUSD',1e5,'2003-08'),'NZDUSD':('NZDUSD',1e5,'2003-08'),'GBPJPY':('GBPJPY',1e3,'2003-08'),
      'XAUUSD':('XAUUSD',1e3,'2003-05'),'US100':('USATECHIDXUSD',1e3,'2011-09'),'US30':('USA30IDXUSD',1e3,'2013-09'),
      'GER40':('DEUIDXEUR',1e3,'2013-09')}
END='2026-10'
S=requests.Session(); S.headers['User-Agent']='curl/8.5.0'
def fetch(code,y,m,side):
    fn=f'{RAW}{code}_{y}_{m:02d}_{side}.bi5'
    if os.path.exists(fn): return fn
    url=f'https://datafeed.dukascopy.com/datafeed/{code}/{y}/{m-1:02d}/{side}_candles_hour_1.bi5'
    for k in range(30):
        try:
            r=S.get(url,timeout=60)
            if r.status_code==200: open(fn,'wb').write(r.content); time.sleep(0.4); return fn
            if r.status_code==404: open(fn,'wb').write(b''); return fn
            wait=min(300,30*(k+1)) if r.status_code==429 else 5*(k+1)
        except Exception as e:
            wait=10*(k+1)
        print(f'  retry {k+1} {url} wait {wait}s', flush=True); time.sleep(wait)
    raise RuntimeError(url)

def decode(fn,y,m,fac):
    b=open(fn,'rb').read()
    if not b: return None
    d=lzma.decompress(b); n=len(d)//24
    a=np.frombuffer(d,dtype='>u4').reshape(n,6)
    t=pd.Timestamp(year=y,month=m,day=1)+pd.to_timedelta(a[:,0].astype(np.int64),unit='s')
    vol=np.frombuffer(d,dtype='>f4').reshape(n,6)[:,5]
    return pd.DataFrame({'open':a[:,1]/fac,'close':a[:,2]/fac,'low':a[:,3]/fac,'high':a[:,4]/fac,'volume':vol.astype(float)},index=t)
def months(start):
    return [(p.year,p.month) for p in pd.period_range(start,END,freq='M')]
if __name__=='__main__':
    os.makedirs(RAW,exist_ok=True)
    for sym in (sys.argv[1:] or INST):
        code,fac,st=INST[sym]; ms=months(st)
        jobs=[(code,y,m,s) for (y,m) in ms for s in ('BID','ASK')]
        files=[fetch(*j) for j in jobs]
        parts={'BID':[],'ASK':[]}
        for (c,y,m,s),fn in zip(jobs,files):
            df=decode(fn,y,m,fac)
            if df is not None: parts[s].append(df)
        bid=pd.concat(parts['BID']); ask=pd.concat(parts['ASK'])
        df=bid.join(ask,rsuffix='_ask',how='inner')
        df=df[(df.volume>0)|(df.volume_ask>0)]
        df=df[~df.index.duplicated()].sort_index()
        df.to_pickle(f'{OUT}{sym}_H1_bidask.pkl')
        empty=sum(1 for f in files if os.path.getsize(f)==0)
        print(sym, len(df), df.index[0], df.index[-1], 'files', len(files), 'missing(404)', empty,
              'median spread', round(float((df.open_ask-df.open).median()),6), flush=True)
