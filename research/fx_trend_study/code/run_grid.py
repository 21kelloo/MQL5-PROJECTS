import engine as E, pandas as pd, numpy as np, itertools, sys
RES='/home/claude/fxresearch/results'+('_duka' if E.SRC=='duka' else '')
YEND=2027 if E.SRC=='duka' else 2024
from multiprocessing import Pool
SYMS=sys.argv[1:] or ['AUDUSD','NZDUSD','GBPJPY','XAUUSD','US100','US30','GER40']; TFS=['H4','D1']
ST=[(1.5,2.5),(2.0,3.0),(3.0,4.0)]
GRID={'A':[dict(n=n,stop=s,trail=t) for n in (15,20,30) for s,t in ST],
      'B':[dict(n=n,stop=s,trail=t) for n in (40,55,70) for s,t in ST],
      'C':[dict(pct=p,roc=r) for p in (10,20,30) for r in (5,10,20)],
      'D':[dict(chop=c,roc=r) for c in (45,50,55) for r in (5,10,20)],
      'E':[dict(exp=e,er=r) for e in (1.1,1.2,1.4) for r in (0.2,0.3,0.4)],
      'F':[dict(wait=w,tol=t) for w in (5,10,20) for t in (0.1,0.25,0.5)]}
def job(a):
    sym,tf=a; x=E.prep(sym,tf); rows=[]; trades={}
    for s,ps in GRID.items():
        for j,p in enumerate(ps):
            t=E.run(sym,tf,s,p,x=x); trades[(s,j)]=t
            for per,ts in list(E.split(t,sym).items())+[('all',t)]:
                m=E.metrics(ts); m.update(sym=sym,tf=tf,strat=s,pid=j,params=str(p),period=per); rows.append(m)
    # walk-forward: fit on previous 4 calendar years (best avgR, >=15 trades), trade the next year
    wf=[]
    for s,ps in GRID.items():
        yrs=sorted(set(trades[(s,0)].entry_t.dt.year))
        if not yrs: continue
        y0=min(t.entry_t.dt.year.min() for (ss,_),t in trades.items() if ss==s and len(t))
        for Y in range(y0+4, YEND):
            best=None
            for j in range(len(ps)):
                t=trades[(s,j)]; f=t[(t.entry_t.dt.year>=Y-4)&(t.entry_t.dt.year<Y)]
                if len(f)>=15 and (best is None or f.R.mean()>best[0]): best=(f.R.mean(),j)
            if best is None: continue
            t=trades[(s,best[1])]; te=t[t.entry_t.dt.year==Y]
            for r in te.itertuples(): wf.append((sym,tf,s,Y,best[1],r.entry_t,r.exit_t,r.R,r.costR,r.mfeR,r.maeR))
    return rows,wf
if __name__=='__main__':
    with Pool(2) as P: res=P.map(job,list(itertools.product(SYMS,TFS)))
    pd.DataFrame([r for rr,_ in res for r in rr]).to_csv(RES+'/grid_metrics'+('_'+'_'.join(sys.argv[1:]) if sys.argv[1:] else '')+'.csv',index=False)
    pd.DataFrame([w for _,ww in res for w in ww],columns=['sym','tf','strat','year','pid','entry_t','exit_t','R','costR','mfeR','maeR']).to_csv(RES+'/walkforward_trades'+('_'+'_'.join(sys.argv[1:]) if sys.argv[1:] else '')+'.csv',index=False)
    print('done')
