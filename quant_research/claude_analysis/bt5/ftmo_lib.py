import numpy as np, pandas as pd, json
rng=np.random.default_rng(7)
t=pd.read_pickle('bt5/t.pkl')
SHIFT=pd.Timedelta(hours=1)          # Tickmill server (GMT+2/+3) -> CE(S)T is 1h behind
INIT=100000.0
def day_table(cons):
    # events: winners at close; losers at open (conservative floating-loss proxy) or at close (realized only)
    ev_t=np.where((t.net<0)&cons, t.open, t.close)
    ev=pd.DataFrame({'t':pd.to_datetime(ev_t)-SHIFT,'R':t.R.values}).sort_values('t')
    ev['day']=ev.t.dt.normalize()
    g=ev.groupby('day').R
    net=g.sum(); mn=g.apply(lambda s: min(0.0,s.cumsum().min()))
    opened=(t.open-SHIFT).dt.normalize().value_counts()
    days=pd.bdate_range((t.open.min()-SHIFT).normalize(),(t.close.max()-SHIFT).normalize())
    df=pd.DataFrame(index=days); df['net']=net.reindex(days).fillna(0); df['mn']=mn.reindex(days).fillna(0)
    df['op']=opened.reindex(days).fillna(0)>0
    return df
def run(seq_idx, D, risk, mode, target):
    """seq_idx: (N,S) day indices (-1 = no data). returns status (1 pass,-1 fail,0 unfinished), days used"""
    N,S=seq_idx.shape; sc=INIT*risk/100.0
    bal=np.full(N,INIT); hi=np.full(N,INIT); st=np.zeros(N,int); used=np.zeros(N,int); tdays=np.zeros(N,int)
    best=np.zeros(N); pos_sum=np.zeros(N)
    dl=0.05 if mode=='2step' else 0.03
    for k in range(S):
        idx=seq_idx[:,k]; act=(st==0)&(idx>=0)
        if not act.any(): break
        ii=idx[act]
        net=D.net.values[ii]*sc; mn=D.mn.values[ii]*sc; op=D.op.values[ii]
        b=bal[act]
        floor_daily=b-dl*INIT
        floor_max=np.full_like(b,INIT*0.9) if mode=='2step' else np.maximum(INIT,hi[act])*0.9
        low=b+mn
        fail=(low<floor_daily-1e-9)|(low<floor_max-1e-9)
        nb=b+net
        tdays[act]+=op; used[act]+=1
        newbest=np.maximum(best[act],net); best[act]=newbest
        pos_sum[act]+=np.maximum(net,0)
        prof=nb-INIT
        if mode=='2step':
            ok=(prof>=target*INIT)&(tdays[act]>=4)
        else:
            ok=(prof>=target*INIT)&(newbest<=0.5*prof+1e-9)   # Consistency rule (orders from 12 Oct 2026)
        s=np.where(fail,-1,np.where(ok,1,0))
        st[act]=s; bal[act]=nb
        if mode!='2step': hi[act]=np.maximum(hi[act],nb)
    return st,used
