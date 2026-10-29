import numpy as np, pandas as pd, json
exec(open('/home/claude/bt6/ftmo_lib.py').read())
base=t.copy()
daily=base.groupby(((base.close-SHIFT).dt.normalize())).R.sum()
print('days <=-3R:',(daily<=-3).sum(),' <=-4R:',(daily<=-4).sum(),' <=-5R:',(daily<=-5).sum(),'of',len(daily))
SL={'USTEC':1.0,'XAUUSD':0.10}
stress=base.R-2*base.vpp.abs()*base.sym.map(SL)/1500
print('expectancy base %.4f stressed %.4f'%(base.R.mean(),stress.mean()))
for s in ['VB','NO','SD','GS']:
    m=base.strat==s; print(s,'avgR %.3f -> %.3f'%(base.R[m].mean(),stress[m].mean()))
out={}
for name,mask,R in [('full',np.ones(len(base),bool),base.R),('exGS',(base.strat!='GS').values,base.R),
                    ('full_stress',np.ones(len(base),bool),stress),('exGS_stress',(base.strat!='GS').values,stress)]:
    t=base[mask].copy(); t['R']=R[mask].values
    globals()['t']=t
    D=day_table(True); nd=len(D); out[name]={}
    for risk in [0.5,0.75,1.0]:
        N=20000;S=750
        s1,u1=run(rng.integers(0,nd,(N,S)),D,risk,'2step',0.10); s2,u2=run(rng.integers(0,nd,(N,S)),D,risk,'2step',0.05)
        s3,u3=run(rng.integers(0,nd,(N,S)),D,risk,'1step',0.10); both=(s1==1)&(s2==1)
        seqh=np.arange(nd)[:,None]+np.arange(nd)[None,:]; seqh=np.where(seqh<nd,seqh,-1)
        h1,hu1=run(seqh,D,risk,'2step',0.10); h3,hu3=run(seqh,D,risk,'1step',0.10)
        st2=np.zeros(nd,int); pidx=np.where(h1==1)[0]
        if len(pidx):
            s0=pidx+hu1[pidx]; q=s0[:,None]+np.arange(nd)[None,:]; q=np.where(q<nd,q,-1); a,_=run(q,D,risk,'2step',0.05); st2[pidx]=a
        fin2=(h1==-1)|((h1==1)&(st2!=0)); fin3=h3!=0
        out[name][risk]=dict(two_step=both.mean(),one_step=(s3==1).mean(),days2=float(np.median((u1+u2)[both])) if both.any() else None,
                             hist_two=((h1==1)&(st2==1))[fin2].mean(),hist_one=(h3[fin3]==1).mean())
        print(name,risk,{k:round(v,3) for k,v in out[name][risk].items() if v is not None})
json.dump(out,open('/home/claude/bt6/ftmo2.json','w'),default=float,indent=1)
