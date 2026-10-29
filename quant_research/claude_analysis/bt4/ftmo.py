import numpy as np, pandas as pd, json
rng=np.random.default_rng(7)
t=pd.read_pickle('bt4/t.pkl')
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
res={}
risks=[0.25,0.5,0.75,1.0,1.25,1.5]
for variant,cons in [('realized',False),('conservative',True)]:
    D=day_table(cons); nd=len(D)
    res[variant]={}
    for risk in risks:
        r={}
        # --- bootstrap (days resampled with replacement), cap 750 trading days ---
        N=20000; S=750
        seq=rng.integers(0,nd,size=(N,S))
        s1,u1=run(seq,D,risk,'2step',0.10)
        seq2=rng.integers(0,nd,size=(N,S))
        s2,u2=run(seq2,D,risk,'2step',0.05)
        both=(s1==1)&(s2==1)
        s3,u3=run(rng.integers(0,nd,size=(N,S)),D,risk,'1step',0.10)
        r['boot']=dict(p1_pass=(s1==1).mean(),p1_fail=(s1==-1).mean(),p2_pass_given=(s2==1).mean(),two_step=both.mean(),
                       two_step_days_med=float(np.median((u1+u2)[both])) if both.any() else None,
                       p1_days_med=float(np.median(u1[s1==1])) if (s1==1).any() else None,
                       one_step=(s3==1).mean(),one_step_fail=(s3==-1).mean(),one_step_days_med=float(np.median(u3[s3==1])) if (s3==1).any() else None)
        # --- historical rolling start (real sequence) ---
        starts=np.arange(nd); S=nd
        seqh=starts[:,None]+np.arange(S)[None,:]; seqh=np.where(seqh<nd,seqh,-1)
        h1,hu1=run(seqh,D,risk,'2step',0.10)
        # phase 2 starts the day after phase 1 passes
        st2=np.full(nd,0); hu2=np.zeros(nd,int)
        pidx=np.where(h1==1)[0]
        if len(pidx):
            s0=pidx+hu1[pidx]
            seq2h=s0[:,None]+np.arange(S)[None,:]; seq2h=np.where(seq2h<nd,seq2h,-1)
            a,b=run(seq2h,D,risk,'2step',0.05); st2[pidx]=a; hu2[pidx]=b
        h3,hu3=run(seqh,D,risk,'1step',0.10)
        fin1=h1!=0; fin2=(h1==-1)|((h1==1)&(st2!=0)); fin3=h3!=0
        r['hist']=dict(n_starts=int(nd),p1_pass=(h1[fin1]==1).mean(),two_step=((h1==1)&(st2==1))[fin2].mean(),
                       one_step=(h3[fin3]==1).mean(),
                       two_step_days_med=float(np.median((hu1+hu2)[(h1==1)&(st2==1)])) if ((h1==1)&(st2==1)).any() else None,
                       one_step_days_med=float(np.median(hu3[h3==1])) if (h3==1).any() else None)
        res[variant][risk]=r
        print(variant,risk,{k:round(v,3) if isinstance(v,float) else v for k,v in r['boot'].items()},'| hist 2s',round(r['hist']['two_step'],3),'1s',round(r['hist']['one_step'],3))
# what kills attempts: daily vs max loss (conservative, 1%)
json.dump(res,open('bt4/ftmo.json','w'),default=float,indent=1)
# weekend holds
wk=((t.close.dt.normalize()-t.open.dt.normalize()).dt.days>=2)&(t.open.dt.dayofweek>=3)
spans=t[(t.open.dt.isocalendar().week!=t.close.dt.isocalendar().week)|( (t.close-t.open).dt.days>=3)]
print('trades held over weekend:',len(spans),spans.strat.value_counts().to_dict())
