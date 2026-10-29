import numpy as np, pandas as pd
rng=np.random.default_rng(5)
t=pd.read_pickle('t.pkl'); dm=pd.read_pickle('dm.pkl')
V={'A: current 4':dict(VB=1,NO=1,SD=1,GS=1),
   'B: 4 + 6J':dict(VB=1,NO=1,SD=1,GS=1,RJ=1),
   'C: 4 + IBS':dict(VB=1,NO=1,SD=1,GS=1,IB=1),
   'D: all 6':dict(VB=1,NO=1,SD=1,GS=1,IB=1,RJ=1),
   'E: all 6, SD 0.5':dict(VB=1,NO=1,SD=.5,GS=1,IB=1,RJ=1),
   'F: 5, no SD':dict(VB=1,NO=1,GS=1,IB=1,RJ=1)}
def wR(w): return t.R*t.strat.map(w).fillna(0)
# conservative intraday: losers booked at open time, winners at close
def daily(w,cons=True):
    r=wR(w); when=np.where((r<0)&cons,t.open,t.close)
    s=pd.Series(r.values,index=pd.to_datetime(when).normalize()).groupby(level=0).sum()
    days=pd.bdate_range(t.open.min().normalize(),t.close.max().normalize()); return s.reindex(days).fillna(0)
def maxdd(x):
    eq=np.cumsum(x); pk=np.maximum.accumulate(np.r_[0,eq])[1:]; return (pk-eq).max()
def underwater(x):
    eq=np.cumsum(x); pk=np.maximum.accumulate(np.r_[0,eq]); best=cur=0
    for i,e in enumerate(eq):
        cur = 0 if e>=pk[i] else cur+1; best=max(best,cur)
    return best
# open risk concurrency
ev=[]
for o,c,s in zip(t.open,t.close,t.strat): ev.append((o,1,s)); ev.append((c,-1,s))
ev.sort(key=lambda x:(x[0],x[1]))
out={}
for k,w in V.items():
    d=daily(w); dr=daily(w,False)
    tot=d.sum(); dd=maxdd(d.values); ddr=maxdd(dr.values)
    # MC: shuffle days (block of 5 days to keep some clustering)
    vals=d.values; n=len(vals); B=5; nb=n//B
    blocks=vals[:nb*B].reshape(nb,B)
    mc=np.array([maxdd(blocks[rng.integers(0,nb,nb)].ravel()) for _ in range(3000)])
    yrs=np.array([vals[rng.integers(0,n,252)].sum() for _ in range(20000)])
    m=d.resample('ME').sum(); y=d.resample('YE').sum()
    cur=0; mx=0
    for (tm,inc,s) in ev:
        if s in w and w[s]>0: cur+=inc*w[s]; mx=max(mx,cur)
    out[k]=dict(R=tot,R_yr=tot/(n/252),maxDD=dd,maxDD_closed=ddr,ret_dd=tot/dd,mc50=np.median(mc),mc95=np.percentile(mc,95),mc99=np.percentile(mc,99),
                worst_day=d.min(),worst_wk=d.resample('W').sum().min(),worst_mo=m.min(),neg_months=(m<0).mean(),
                p_loss_yr=(yrs<0).mean(),uw_days=underwater(d.values),sharpe=vals.mean()/vals.std()*np.sqrt(252),maxopenR=mx,
                **{f'y{i.year}':v for i,v in y.items()})
O=pd.DataFrame(out).T; pd.set_option('display.width',260)
print(O.round(2).to_string())
O.to_pickle('ports.pkl')
