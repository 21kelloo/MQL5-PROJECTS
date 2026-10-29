import numpy as np, pandas as pd, json
rng=np.random.default_rng(11)
exec(open('/home/claude/bt4/ftmo_lib.py').read().replace("t=pd.read_pickle('bt4/t.pkl')","t=None"))
t3=pd.read_pickle('bt/t.pkl'); t4=pd.read_pickle('bt4/t.pkl')
a,b=pd.Timestamp('2021-07-29'),pd.Timestamp('2023-01-13')
fill=t3[(t3.sym=='USTEC')&(t3.open>=a)&(t3.open<b)]
t5=pd.concat([t4,fill]).sort_values('close').reset_index(drop=True)
t5.to_pickle('bt4/t_repaired.pkl')
def pf(x): return x[x>0].sum()/-x[x<0].sum()
def maxdd(eq):
    e=np.concatenate([[0],eq]); return (np.maximum.accumulate(e)-e).max()
def metrics(tt,label):
    global t
    r=tt.R.values; n=len(r)
    daily=tt.groupby(tt.close.dt.normalize()).R.sum()
    dv=daily.values; dds=np.array([maxdd(np.cumsum(rng.permutation(dv))) for _ in range(4000)])
    alld=pd.bdate_range(daily.index.min(),daily.index.max()); s=daily.reindex(alld,fill_value=0).values
    yrs=np.array([rng.choice(s,252).sum() for _ in range(6000)])
    wk=tt[(tt.open.dt.isocalendar().week!=tt.close.dt.isocalendar().week)|((tt.close-tt.open).dt.days>=3)]
    gold=tt[tt.sym=='XAUUSD']; pp=(2*gold.vpp.abs()/1500)
    t=tt; D=day_table(True); nd=len(D); N=20000;S=750
    s1,u1=run(rng.integers(0,nd,(N,S)),D,0.75,'2step',0.10); s2,u2=run(rng.integers(0,nd,(N,S)),D,0.75,'2step',0.05)
    s3,u3=run(rng.integers(0,nd,(N,S)),D,0.5,'1step',0.10)
    seqh=np.arange(nd)[:,None]+np.arange(nd)[None,:]; seqh=np.where(seqh<nd,seqh,-1)
    h1,hu1=run(seqh,D,0.75,'2step',0.10); st2=np.zeros(nd,int); pidx=np.where(h1==1)[0]
    if len(pidx):
        q=(pidx+hu1[pidx])[:,None]+np.arange(nd)[None,:]; q=np.where(q<nd,q,-1); st2[pidx]=run(q,D,0.75,'2step',0.05)[0]
    fin2=(h1==-1)|((h1==1)&(st2!=0))
    return dict(version=label,trades=n,net_R=r.sum(),avgR=r.mean(),pf=pf(r),t_stat=r.mean()/(r.std(ddof=1)/np.sqrt(n)),
                hist_dd_R=maxdd(np.cumsum(dv)),mc95_dd_R=np.percentile(dds,95),worst_day_R=dv.min(),days_le_m4R=int((dv<=-4).sum()),
                p_loss_year=(yrs<0).mean(),be_slip_gold=gold.R.sum()/pp.sum(),weekend_holds=len(wk),
                ftmo2_075_mc=((s1==1)&(s2==1)).mean(),ftmo2_075_hist=((h1==1)&(st2==1))[fin2].mean(),ftmo1_05_mc=(s3==1).mean(),
                gs_avgR=tt[tt.strat=='GS'].R.mean(),ustec_trades=int((tt.sym=='USTEC').sum()))
rows=[metrics(t3,'Previous run'),metrics(t4,'New run (as tested)'),metrics(t5,'New run, USTEC gap filled')]
for r in rows: print({k:(round(v,3) if isinstance(v,float) else v) for k,v in r.items()})
json.dump(rows,open('/home/claude/bt4/compare.json','w'),default=float,indent=0)
# repaired FTMO by risk (for variants table)
t=t5; D=day_table(True); nd=len(D); out=[]
for risk in [0.5,0.75,1.0]:
    N=20000;S=750
    s1,u1=run(rng.integers(0,nd,(N,S)),D,risk,'2step',0.10); s2,u2=run(rng.integers(0,nd,(N,S)),D,risk,'2step',0.05); s3,_=run(rng.integers(0,nd,(N,S)),D,risk,'1step',0.10)
    seqh=np.arange(nd)[:,None]+np.arange(nd)[None,:]; seqh=np.where(seqh<nd,seqh,-1)
    h1,hu1=run(seqh,D,risk,'2step',0.10); h3,_=run(seqh,D,risk,'1step',0.10); st2=np.zeros(nd,int); pidx=np.where(h1==1)[0]
    if len(pidx):
        q=(pidx+hu1[pidx])[:,None]+np.arange(nd)[None,:]; q=np.where(q<nd,q,-1); st2[pidx]=run(q,D,risk,'2step',0.05)[0]
    both=(s1==1)&(s2==1); fin2=(h1==-1)|((h1==1)&(st2!=0)); fin3=h3!=0
    out.append(dict(variant='USTEC gap filled',risk_pct=risk,two_step_mc=both.mean(),two_step_hist=((h1==1)&(st2==1))[fin2].mean(),one_step_mc=(s3==1).mean(),one_step_hist=(h3[fin3]==1).mean(),days_med=float(np.median((u1+u2)[both]))))
    print(out[-1])
json.dump(out,open('/home/claude/bt4/ftmo_repaired.json','w'),default=float,indent=0)
