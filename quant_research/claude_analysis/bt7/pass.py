import numpy as np, pandas as pd, json
rng=np.random.default_rng(21)
src=open('/home/claude/bt5/ftmo_lib.py').read().replace("t=pd.read_pickle('bt5/t.pkl')","t=None")
exec(src)
t7=pd.read_pickle('/home/claude/bt7/t.pkl'); t5=pd.read_pickle('/home/claude/bt5/t.pkl')
def pf(x): return x[x>0].sum()/-x[x<0].sum()
g=t7[t7.strat=='GS']; f=g[g.open.dt.dayofweek==4]
print('GS Friday trades by side:',{s:(len(x),round(x.R.sum(),1),round(x.R.mean(),3)) for s,x in f.groupby('side')})
t7L=t7[~((t7.strat=='GS')&(t7.side=='short'))].copy()
print('new run without GS shorts (estimate): n %d netR %.1f avgR %.3f PF %.2f'%(len(t7L),t7L.R.sum(),t7L.R.mean(),pf(t7L.R)))
out={}
for lab,tt in [('Shorts+Fri OFF',t5),('Shorts+Fri ON',t7),('Fri ON, shorts removed (est.)',t7L)]:
    globals()['t']=tt; D=day_table(True); nd=len(D); out[lab]={}
    for risk in [0.5,0.75,1.0]:
        N=20000;S=750
        s1,u1=run(rng.integers(0,nd,(N,S)),D,risk,'2step',0.10); s2,u2=run(rng.integers(0,nd,(N,S)),D,risk,'2step',0.05)
        s3,u3=run(rng.integers(0,nd,(N,S)),D,risk,'1step',0.10); both=(s1==1)&(s2==1)
        seqh=np.arange(nd)[:,None]+np.arange(nd)[None,:]; seqh=np.where(seqh<nd,seqh,-1)
        h1,hu1=run(seqh,D,risk,'2step',0.10); h3,_=run(seqh,D,risk,'1step',0.10); st2=np.zeros(nd,int); pidx=np.where(h1==1)[0]
        if len(pidx):
            q=(pidx+hu1[pidx])[:,None]+np.arange(nd)[None,:]; q=np.where(q<nd,q,-1); st2[pidx]=run(q,D,risk,'2step',0.05)[0]
        fin2=(h1==-1)|((h1==1)&(st2!=0)); fin3=h3!=0
        r=dict(two_mc=both.mean(),two_hist=((h1==1)&(st2==1))[fin2].mean(),days=float(np.median((u1+u2)[both])),one_mc=(s3==1).mean(),one_hist=(h3[fin3]==1).mean())
        out[lab][risk]=r; print(lab,risk,{k:round(v,3) for k,v in r.items()})
json.dump(out,open('/home/claude/bt7/pass.json','w'),default=float)
