import json, numpy as np, pandas as pd
rng=np.random.default_rng(5)
def load(p):
    t=pd.DataFrame(json.load(open(p))); t['open']=pd.to_datetime(t.open,format='%Y.%m.%d %H:%M:%S'); t['close']=pd.to_datetime(t.close,format='%Y.%m.%d %H:%M:%S')
    t=t.sort_values('close').reset_index(drop=True); t['R']=t.net/1500; return t
t5=load('/home/claude/bt5/trades.json'); t7=load('/home/claude/bt7/trades.json'); t7.to_pickle('/home/claude/bt7/t.pkl')
def pf(x): return x[x>0].sum()/-x[x<0].sum()
def maxdd(r): e=np.concatenate([[0],np.cumsum(r)]); return (np.maximum.accumulate(e)-e).max()
def sat(tt): return sum(any(d.dayofweek==5 for d in pd.date_range(a.normalize(),b.normalize())) for a,b in zip(tt.open,tt.close))
def stats(t,lab):
    r=t.R.values; daily=t.groupby(t.close.dt.normalize()).R.sum()
    y=t.groupby(t.close.dt.year).R.sum()
    ev=pd.concat([pd.DataFrame({'t':t.open,'d':1}),pd.DataFrame({'t':t.close,'d':-1})]).sort_values(['t','d'])
    g=t[t.strat=='GS']; gev=pd.concat([pd.DataFrame({'t':g.open,'d':1}),pd.DataFrame({'t':g.close,'d':-1})]).sort_values(['t','d'])
    return dict(run=lab,trades=len(r),netR=r.sum(),avgR=r.mean(),pf=pf(r),t=r.mean()/(r.std(ddof=1)/np.sqrt(len(r))),ddR=maxdd(daily.values),
                worst_day=daily.min(),days_le_m5=int((daily<=-5).sum()),losing_years=int((y<0).sum()),worst_year=y.min(),
                weekend=sat(t),max_open=int(ev.d.cumsum().max()),gs_max_open=int(gev.d.cumsum().max()))
for t,lab in [(t5,'Shorts+Fri OFF'),(t7,'Shorts+Fri ON')]:
    print({k:(round(v,3) if isinstance(v,(float,np.floating)) else v) for k,v in stats(t,lab).items()})
print('\nPer strategy (n, netR, avgR, PF):')
for s in ['VB','NO','SD','GS']:
    a,b=t5[t5.strat==s],t7[t7.strat==s]
    print(s, (len(a),round(a.R.sum(),1),round(a.R.mean(),3),round(pf(a.R),2)),'->',(len(b),round(b.R.sum(),1),round(b.R.mean(),3),round(pf(b.R),2)))
g=t7[t7.strat=='GS']
print('\nGS in new run by side:')
for sd,x in g.groupby('side'): print(' ',sd,'n',len(x),'win %.1f%%'%(100*(x.R>0).mean()),'avgR %.3f PF %.2f netR %.1f t %.2f'%(x.R.mean(),pf(x.R),x.R.sum(),x.R.mean()/(x.R.std()/np.sqrt(len(x)))))
print('  shorts by year',g[g.side=='short'].groupby(g.close.dt.year).R.sum().round(1).to_dict())
print('  longs  by year',g[g.side=='long'].groupby(g.close.dt.year).R.sum().round(1).to_dict())
print('GS by weekday (new):'); 
for d,x in g.groupby(g.open.dt.dayofweek): print('  ',['Mon','Tue','Wed','Thu','Fri','Sat','Sun'][d],'n',len(x),'avgR %.3f netR %.1f'%(x.R.mean(),x.R.sum()))
gl5=t5[(t5.strat=='GS')]; gl7=g[g.side=='long']
print('GS longs old n %d avgR %.3f netR %.1f | new longs n %d avgR %.3f netR %.1f'%(len(gl5),gl5.R.mean(),gl5.R.sum(),len(gl7),gl7.R.mean(),gl7.R.sum()))
print('portfolio by year old',t5.groupby(t5.close.dt.year).R.sum().round(1).to_dict())
print('portfolio by year new',t7.groupby(t7.close.dt.year).R.sum().round(1).to_dict())
gy5=t5[t5.strat=='GS'].groupby(t5.close.dt.year).R.sum(); gy7=g.groupby(g.close.dt.year).R.sum(); print('GS by year old',gy5.round(1).to_dict(),'\nGS by year new',gy7.round(1).to_dict())
