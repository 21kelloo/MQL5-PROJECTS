"""Flash Trigger ORB replica. Data server time = NY+7. Signal bars = tf minutes, management on M1.
Entry: signal bar close beyond range -> fill next M1 open (+spread for longs). SL = other side, TP = close +/- RR*dist.
EOD as coded: 23:59 UTC check only fires on bars stamped >= 23:59 UTC -> never on M5/M15 (positions run until SL/TP)."""
import numpy as np, pandas as pd
FILES={'NAS':'US100','US500':'US500','XAU':'XAUUSD'}; SPF={'NAS':0.00008,'US500':0.00011,'XAU':0.0001}
_c={}
def load(s):
    if s not in _c:
        d=pd.read_pickle(f'cache/{FILES[s]}.pkl')[['open','high','low','close']]
        _c[s]=d[~d.index.duplicated()].sort_index()
    return _c[s]
def utc_of(idx):
    ny=(idx-pd.Timedelta(hours=7)).tz_localize('America/New_York',ambiguous='NaT',nonexistent='NaT')
    return ny.tz_convert('UTC').tz_localize(None), (idx-pd.Timedelta(hours=7))
def run(sym='NAS',tf=15,mode='utc',hh=14,mm=30,rr=3.0,eod='never',cost=True,start=None):
    d=load(sym); 
    if start: d=d[start:]
    t1=d.index.values; O,H,L,C=(d[c].values for c in ['open','high','low','close'])
    sb=d.resample(f'{tf}min',label='left',closed='left').agg({'open':'first','high':'max','low':'min','close':'last'}).dropna()
    utc,ny=utc_of(sb.index)
    key=(utc.hour*100+utc.minute) if mode=='utc' else (ny.hour*100+ny.minute)
    tgt=hh*100+mm
    sp_f=SPF[sym] if cost else 0
    ndays=sb.index.normalize()
    out=[]; busy_until=np.datetime64('1970-01-01')
    st=sb.index.values; sh,sl_,sc=sb.high.values,sb.low.values,sb.close.values
    idx_t=np.where(key.values==tgt)[0]
    for i in idx_t:
        if pd.Timestamp(st[i]).weekday()>=5: continue
        if st[i]<busy_until: continue          # still in previous trade (position != 0)
        hi,lo=sh[i],sl_[i]; day=ndays[i]
        # scan subsequent signal bars same local day (range resets on new local date)
        if mode=='utc': loc_day=utc[i].normalize()
        j=i+1; ent=None
        while j<len(st):
            if mode=='utc' and utc[j].normalize()!=loc_day: break
            if mode=='ny' and ny[j].normalize()!=ny[i].normalize(): break
            if st[j]<busy_until: j+=1; continue
            c=sc[j]
            if c>hi: ent=(j,1,lo,c+rr*(c-lo)); break
            if c<lo: ent=(j,-1,hi,c-rr*(hi-c)); break
            j+=1
        if ent is None: continue
        j,dr,sl,tp=ent
        k=np.searchsorted(t1,st[j]+np.timedelta64(tf,'m'))
        if k>=len(t1): break
        sp=sp_f*O[k]; ep=O[k]+(sp if dr==1 else 0)
        R=abs(ep-sl)
        if R<=0 or (dr==1 and O[k]<=sl) or (dr==-1 and O[k]+sp>=sl): continue
        # eod time
        if eod=='never': ex_t=None
        else:
            e_ny=pd.Timestamp(st[j])-pd.Timedelta(hours=7)
            ex_t=np.datetime64(e_ny.normalize()+pd.Timedelta(hours=16)+pd.Timedelta(hours=7))  # 16:00 NY in server time
        res=None; kk=k
        while kk<len(t1):
            if ex_t is not None and t1[kk]>=ex_t:
                px=O[kk] if dr==1 else O[kk]+sp; res=(px-ep)*dr; break
            o,h,l,c=O[kk],H[kk],L[kk],C[kk]
            pts=[l,h] if c>=o else [h,l]
            if kk==k: pts=[o]+pts
            for p in pts:
                q=p if dr==1 else p+sp
                if (q-sl)*dr<=0: res=(min(q,sl) if dr==1 else max(q,sl)) if p==o and kk>k else sl; res=(res-ep)*dr; break
                if (q-tp)*dr>=0: res=(tp-ep)*dr; break
            if res is not None: break
            kk+=1
        if res is None: break
        busy_until=t1[min(kk,len(t1)-1)]
        out.append((pd.Timestamp(t1[k]),dr,R,res/R,(t1[kk]-t1[k]).astype('timedelta64[h]').astype(int)))
    return pd.DataFrame(out,columns=['time','dir','R','r','hold_h'])
def stt(t,lab):
    r=t.r.values; eq=np.cumsum(r); dd=(np.maximum.accumulate(np.r_[0,eq])[1:]-eq).max()
    pf=r[r>0].sum()/max(1e-9,-r[r<0].sum())
    yr=t.groupby(t.time.dt.year).r.sum().round(1).to_dict()
    print(f'{lab:34s} n={len(r):4d} win={(r>0).mean()*100:4.1f}% avgR={r.mean():+.3f} totR={r.sum():6.1f} PF={pf:4.2f} DD={dd:5.1f}R hold~{t.hold_h.median():.0f}h {yr}',flush=True)
if __name__=='__main__':
    for s in ['NAS','US500','XAU']:
        stt(run(s),f'{s} default (14:30 UTC, never EOD)')
        stt(run(s,mode='ny',hh=9,mm=30),f'{s} 9:30 NY candle, never EOD')
        stt(run(s,mode='ny',hh=9,mm=30,eod='ny16'),f'{s} 9:30 NY, flat 16:00 NY')
    for rr in [1,2]:
        stt(run('NAS',mode='ny',hh=9,mm=30,rr=rr),f'NAS 9:30 NY RR{rr}')
    for tf in [5,30]:
        stt(run('NAS',tf=tf,mode='ny',hh=9,mm=30),f'NAS 9:30 NY M{tf} RR3')
