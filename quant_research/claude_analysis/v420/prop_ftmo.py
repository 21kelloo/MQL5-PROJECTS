import numpy as np, pandas as pd, json, sys
rng=np.random.default_rng(7)
T=pd.read_pickle('t.pkl')
SHIFT=pd.Timedelta(hours=1); INIT=100000.0
V={'A':dict(VB=1,NO=1,SD=1,GS=1),'B':dict(VB=1,NO=1,SD=1,GS=1,RJ=1),'D':dict(VB=1,NO=1,SD=1,GS=1,IB=1,RJ=1),
   'E':dict(VB=1,NO=1,SD=.5,GS=1,IB=1,RJ=1)}
def day_table(t,R):
    ev_t=np.where(R<0, t.open, t.close)
    ev=pd.DataFrame({'t':pd.to_datetime(ev_t)-SHIFT,'R':R}).sort_values('t'); ev['day']=ev.t.dt.normalize()
    g=ev.groupby('day').R; net=g.sum(); mn=g.apply(lambda s: min(0.0,s.cumsum().min()))
    opened=(t.open-SHIFT).dt.normalize().value_counts()
    days=pd.bdate_range((T.open.min()-SHIFT).normalize(),(T.close.max()-SHIFT).normalize())
    df=pd.DataFrame(index=days); df['net']=net.reindex(days).fillna(0); df['mn']=mn.reindex(days).fillna(0)
    df['op']=opened.reindex(days).fillna(0)>0
    return df
src=open('/home/claude/bt5/ftmo_lib.py').read(); i=src.find('def run'); exec(src[i:])
res={}
for k,w in V.items():
    m=T.strat.map(w).fillna(0); t=T[m>0]; R=(t.R*m[m>0]).values
    D=day_table(t,R); nd=len(D); res[k]={}
    for risk in [0.5,0.75,1.0]:
        N=20000; S=750
        s1,u1=run(rng.integers(0,nd,size=(N,S)),D,risk,'2step',0.10)
        s2,u2=run(rng.integers(0,nd,size=(N,S)),D,risk,'2step',0.05)
        both=(s1==1)&(s2==1)
        s3,u3=run(rng.integers(0,nd,size=(N,S)),D,risk,'1step',0.10)
        starts=np.arange(nd); seqh=starts[:,None]+np.arange(nd)[None,:]; seqh=np.where(seqh<nd,seqh,-1)
        h1,hu1=run(seqh,D,risk,'2step',0.10)
        st2=np.zeros(nd,int); pidx=np.where(h1==1)[0]
        s0=pidx+hu1[pidx]; q=s0[:,None]+np.arange(nd)[None,:]; q=np.where(q<nd,q,-1)
        a,_=run(q,D,risk,'2step',0.05); st2[pidx]=a
        fin2=(h1==-1)|((h1==1)&(st2!=0))
        r=dict(two_step=both.mean(),p1=(s1==1).mean(),p2=(s2==1).mean(),days2=float(np.median((u1+u2)[both])),
               one_step=(s3==1).mean(),days1=float(np.median(u3[s3==1])),hist2=((h1==1)&(st2==1))[fin2].mean())
        res[k][risk]=r; print(k,risk,{a:round(b,3) for a,b in r.items()},flush=True)
json.dump(res,open('ftmo_v420.json','w'),indent=1)
