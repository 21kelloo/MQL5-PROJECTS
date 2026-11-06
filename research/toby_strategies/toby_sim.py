import numpy as np, pandas as pd, sys
SG='/tmp/claude-0/-home-claude/23cfed6d-abb7-5b37-a534-9b5b5a3065a0/scratchpad/gdata/sg/'
def ld(p,hdr):
    if hdr: d=pd.read_csv(SG+p,sep='\t',header=0,names=['t','open','high','low','close','volume'],parse_dates=['t'])
    else: d=pd.read_csv(SG+p,sep='\t',header=None,names=['t','open','high','low','close','volume'],parse_dates=['t'])
    return d.set_index('t').sort_index()
def stats(r,t,lab,unit=''):
    r=np.asarray(r); eq=np.cumsum(r); dd=(np.maximum.accumulate(np.r_[0,eq])[1:]-eq).max()
    pf=r[r>0].sum()/max(1e-9,-r[r<0].sum()); s=pd.Series(r,index=pd.DatetimeIndex(t))
    yr=s.groupby(s.index.year).sum()
    print(f'{lab:44s} n={len(r):4d} win={(r>0).mean()*100:4.1f}% PF={pf:4.2f} tot={r.sum():8.1f}{unit} DD={dd:7.1f}{unit} yrs+ {int((yr>0).sum())}/{len(yr)}',flush=True)
    return s
# ---------- A: Donchian mean reversion AUDCAD H1 ----------
def donch_mr(d,period=100,off=0.40,slp=2.0,tpp=1.75,minw=0.00325,cost=0.0002,mode='in'):
    O,H,L,C=(d[c].values for c in ['open','high','low','close']); T=d.index
    hh=pd.Series(H).rolling(period).max().shift(1).values; ll=pd.Series(L).rolling(period).min().shift(1).values
    w=hh-ll
    if mode=='in': up=hh-off*w; dn=ll+off*w
    else: up=hh+off*w; dn=ll-off*w
    pos=0; ep=sl=tp=0; out=[]; ot=[]
    for i in range(period+2,len(C)):
        # manage on bar i (SL/TP intrabar, signal at close i-1 executes at open i)
        sig=0
        if np.isfinite(w[i-1]) and w[i-1]>=minw:
            if C[i-2]>=dn[i-2] and C[i-1]<dn[i-1]: sig=1
            elif C[i-2]<=up[i-2] and C[i-1]>up[i-1]: sig=-1
        if pos!=0 and sig==-pos:
            out.append((O[i]-ep)*pos-cost); ot.append(T[i]); pos=0
        if pos==0 and sig!=0:
            pos=sig; ep=O[i]; ww=w[i-1]; sl=ep-pos*slp*ww; tp=ep+pos*tpp*ww
        if pos!=0:
            hit=None
            if pos==1:
                if L[i]<=sl: hit=sl
                elif H[i]>=tp: hit=tp
            else:
                if H[i]>=sl: hit=sl
                elif L[i]<=tp: hit=tp
            if hit is not None: out.append((hit-ep)*pos-cost); ot.append(T[i]); pos=0
    return np.array(out)*10000, ot   # pips
# ---------- B: HiLo breakout GBPJPY, H1 channel, M15 path, trailing SL ----------
def hilo(m15,tfh='1h',bars=40,filt=1.5,fmode='max',trail=0.35,cost=0.025):
    ch=m15.resample(tfh,label='left',closed='left').agg({'high':'max','low':'min'}).dropna()
    hh=ch.high.rolling(bars).max(); ll=ch.low.rolling(bars).min()
    # channel known at start of each channel bar = previous closed bars
    hh=hh.shift(1); ll=ll.shift(1)
    lv=pd.DataFrame({'hh':hh,'ll':ll}).reindex(m15.index,method='ffill')
    O,H,L,C=(m15[c].values for c in ['open','high','low','close']); HH,LL=lv.hh.values,lv.ll.values; T=m15.index
    pos=0; ep=st=0; out=[]; ot=[]
    for i in range(1,len(C)):
        if pos!=0:
            # trail on path
            pts=[O[i],L[i],H[i]] if C[i]>=O[i] else [O[i],H[i],L[i]]
            for p in pts:
                if (p-st)*pos<=0: out.append((min(p,st) if pos==1 else max(p,st))*0+((st if (p==O[i] and (p-st)*pos<0)==False else p)-ep)*pos-cost); ot.append(T[i]); pos=0; break
                st=max(st,p-trail) if pos==1 else min(st,p+trail)
            continue
        if not np.isfinite(HH[i]): continue
        w=HH[i]-LL[i]
        if (fmode=='max' and w>filt) or (fmode=='min' and w<filt): continue
        if H[i]>HH[i]: pos=1; ep=max(O[i],HH[i]); st=ep-trail
        elif L[i]<LL[i]: pos=-1; ep=min(O[i],LL[i]); st=ep+trail
        if pos!=0:
            p=C[i]
            if (p-st)*pos<=0: out.append((st-ep)*pos-cost); ot.append(T[i]); pos=0
            else: st=max(st,p-trail) if pos==1 else min(st,p+trail)
    return np.array(out)*100, ot  # pips
# ---------- C: Toby gold time range breakout on our XAUUSD M1 (server NY+7, same as Darwinex) ----------
def gold_tr(rs=210,dur=120,slpct=1.2,exitm=960,days=(0,1,2,3,4),spf=0.0001):
    d=pd.read_pickle('cache/XAUUSD.pkl')[['open','high','low','close']]; d=d[~d.index.duplicated()].sort_index()
    out=[]; ot=[]
    for day,g in d.groupby(d.index.normalize()):
        if day.weekday() not in days: continue
        m=(g.index.hour*60+g.index.minute).values
        r=g[(m>=rs)&(m<rs+dur)]
        if len(r)<dur*0.6: continue
        hi,lo=r.high.max(),r.low.min(); R=hi-lo
        a=g[(m>=rs+dur)&(m<exitm)]
        if len(a)==0 or R<=0: continue
        pos=0
        for t,(o,h,l,c) in zip(a.index,a[['open','high','low','close']].values):
            sp=spf*o
            if pos==0:
                if h+sp>=hi: pos=1; ep=max(hi,o+sp); sl=ep-slpct*R
                elif l<=lo: pos=-1; ep=min(lo,o); sl=ep+slpct*R
                else: continue
            if pos==1 and l<=sl: out.append((sl-ep)/R); ot.append(t); break
            if pos==-1 and h+sp>=sl: out.append((ep-sl)/R); ot.append(t); break
        else:
            if pos!=0:
                px=a.close.iloc[-1]; out.append(((px-ep) if pos==1 else (ep-px-spf*px))/R); ot.append(a.index[-1])
    return np.array(out)/slpct, ot  # in R (risk = slpct*range)
if __name__=='__main__':
    ac=ld('forex/audcad/AUDCAD60.csv',False)
    print('AUDCAD H1',ac.index[0],ac.index[-1])
    for mode in ['in','out']:
        r,t=donch_mr(ac,mode=mode); s=stats(r,t,f'A Donchian MR AUDCAD toby settings offset-{mode}',' pip')
        if len(r): print('   by year', s.groupby(s.index.year).sum().round(0).astype(int).to_dict())
    r,t=donch_mr(ac); s=pd.Series(r,index=pd.DatetimeIndex(t))
    for a,b,lab in [('2007','2011','pre-sample 2007-11'),('2012','2021','in-sample 2012-21'),('2022','2023','after 2022')]:
        x=s[a:b]; print(f'   {lab}: n={len(x)} sum={x.sum():.0f} pips avg={x.mean():.1f}')
    for per,off in [(50,0.4),(150,0.4),(100,0.3),(100,0.5)]:
        r,t=donch_mr(ac,period=per,off=off); stats(r,t,f'   sens period{per} off{off}',' pip')
    gj=ld('forex/gbpjpy/GBPJPY_M15.csv',True); print('GBPJPY M15',gj.index[0],gj.index[-1])
    for tfh,b,f,tr in [('1h',40,1.2,0.35),('2h',40,1.5,0.45)]:
        for fm in ['max','min']:
            r,t=hilo(gj,tfh,b,f,fm,tr); s=stats(r,t,f'B HiLo GBPJPY {tfh} {b}bars filt{fm}{f} trail{tr*100:.0f}p',' pip')
            if len(r): print('   by year', s.groupby(s.index.year).sum().round(0).astype(int).to_dict())
    for days,lab in [((0,1,2,3,4),'all days'),((3,4),'Thu+Fri')]:
        r,t=gold_tr(days=days); s=stats(r,t,f'C Toby gold 03:30-05:30, SL120%, exit16:00 {lab}','R')
        print('   by year', s.groupby(s.index.year).sum().round(1).to_dict())
