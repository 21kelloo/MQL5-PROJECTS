import numpy as np, pandas as pd, json
rng=np.random.default_rng(11)
exec(open('/home/claude/bt6/ftmo_lib.py').read().replace("t=pd.read_pickle('bt6/t.pkl')","t=None"))
def pf(x): return x[x>0].sum()/-x[x<0].sum()
def maxdd(eq):
    e=np.concatenate([[0],eq]); return (np.maximum.accumulate(e)-e).max()
def sat_holds(tt):
    o=tt.open.dt.normalize().values.astype('datetime64[D]'); c=tt.close.dt.normalize().values.astype('datetime64[D]')
    n=0
    for a,b in zip(o,c):
        d=np.arange(a,b+np.timedelta64(1,'D')); 
        if any(((x.astype('datetime64[D]').view('int64')-4)%7)==1 for x in d): n+=1   # 1970-01-01 Thu; Sat -> (days-4)%7==... check below
    return n
def sat_holds2(tt):
    n=0
    for a,b in zip(tt.open,tt.close):
        if any(x.dayofweek==5 for x in pd.date_range(a.normalize(),b.normalize())): n+=1
    return n
def metrics(tt,label):
    global t
    r=tt.R.values; n=len(r)
    daily=tt.groupby(tt.close.dt.normalize()).R.sum(); dv=daily.values
    dds=np.array([maxdd(np.cumsum(rng.permutation(dv))) for _ in range(4000)])
    alld=pd.bdate_range(daily.index.min(),daily.index.max()); s=daily.reindex(alld,fill_value=0).values
    yrs=np.array([rng.choice(s,252).sum() for _ in range(6000)])
    gold=tt[tt.sym=='XAUUSD']; pp=(2*gold.vpp.abs()/1500)
    t=tt; D=day_table(True); nd=len(D); N=20000;S=750
    s1,u1=run(rng.integers(0,nd,(N,S)),D,0.75,'2step',0.10); s2,u2=run(rng.integers(0,nd,(N,S)),D,0.75,'2step',0.05)
    s3,u3=run(rng.integers(0,nd,(N,S)),D,0.5,'1step',0.10)
    seqh=np.arange(nd)[:,None]+np.arange(nd)[None,:]; seqh=np.where(seqh<nd,seqh,-1)
    h1,hu1=run(seqh,D,0.75,'2step',0.10); st2=np.zeros(nd,int); pidx=np.where(h1==1)[0]
    if len(pidx):
        q=(pidx+hu1[pidx])[:,None]+np.arange(nd)[None,:]; q=np.where(q<nd,q,-1); st2[pidx]=run(q,D,0.75,'2step',0.05)[0]
    fin2=(h1==-1)|((h1==1)&(st2!=0)); both=(s1==1)&(s2==1)
    return dict(version=label,trades=n,net_R=r.sum(),avgR=r.mean(),pf=pf(r),t_stat=r.mean()/(r.std(ddof=1)/np.sqrt(n)),
                hist_dd_R=maxdd(np.cumsum(dv)),mc95_dd_R=np.percentile(dds,95),worst_day_R=dv.min(),days_le_m4R=int((dv<=-4).sum()),
                p_loss_year=(yrs<0).mean(),be_slip_gold=gold.R.sum()/pp.sum(),weekend_holds=sat_holds2(tt),
                ftmo2_075_mc=both.mean(),ftmo2_075_hist=((h1==1)&(st2==1))[fin2].mean(),ftmo1_05_mc=(s3==1).mean(),
                ftmo2_075_days=float(np.median((u1+u2)[both])),gs_avgR=tt[tt.strat=='GS'].R.mean(),sd_avgR=tt[tt.strat=='SD'].R.mean())
V=[('Previous run','bt'),('Run 4 (spread filter on)','bt4'),('No hard close','bt5'),('Friday hard close','bt6')]
rows=[metrics(pd.read_pickle(f'/home/claude/{d}/t.pkl'),lab) for lab,d in V]
for r in rows: print({k:(round(v,3) if isinstance(v,float) else v) for k,v in r.items()})
json.dump(rows,open('/home/claude/bt6/compare.json','w'),default=float,indent=0)
