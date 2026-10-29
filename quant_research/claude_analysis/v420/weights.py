import numpy as np, pandas as pd
rng=np.random.default_rng(1)
t=pd.read_pickle('t.pkl'); S=['VB','NO','SD','GS','IB','RJ']
days=pd.bdate_range(t.open.min().normalize(),t.close.max().normalize())
dm=t.pivot_table(index=t.close.dt.normalize(),columns='strat',values='R',aggfunc='sum').reindex(days).fillna(0)[S]
def maxdd(x): eq=np.cumsum(x); return (np.maximum.accumulate(np.r_[0,eq])[1:]-eq).max()
def evalw(D,w):
    p=(D*w).sum(1).values; return dict(R=p.sum(),DD=maxdd(p),ret_dd=p.sum()/maxdd(p),sharpe=p.mean()/p.std()*np.sqrt(252))
def schemes(D):
    mu=D.mean(); sd=D.std(); sh=mu/sd
    w={}
    w['equal']=pd.Series(1.0,index=S)
    w['inv-vol']=1/sd
    w['sharpe-tilt']=sh.clip(lower=0)
    t_=sh*np.sqrt(len(D)); w['t-tilt']=t_.clip(lower=0)
    cov=D.cov().values; m=mu.values
    shrink=0.5*cov+0.5*np.diag(np.diag(cov))
    mv=np.linalg.solve(shrink,m); w['mean-var (shrunk)']=pd.Series(np.clip(mv,0,None),index=S)
    out={}
    for k,v in w.items():
        v=v/v.mean()                     # average weight 1
        v=v.clip(0.5,1.5); v=v/v.mean()  # cap 0.5-1.5x, renormalise
        out[k]=v
    return out
IS=dm[dm.index.year<=2023]; OOS=dm[dm.index.year>=2024]
W=schemes(IS)
print('Weights fitted on 2020-2023 (avg 1.0, capped 0.5-1.5):')
print(pd.DataFrame(W).T.round(2).to_string())
# compare OOS at equal portfolio volatility (fair: same overall risk)
base_sd=(IS*W['equal']).sum(1).std()
print('\nOut-of-sample 2024-2026.10, every scheme scaled to the same in-sample volatility as equal weights:')
rows={}
for k,v in W.items():
    sc=base_sd/(IS*v).sum(1).std(); vv=v*sc
    rows[k]=dict(scale=sc,**{f'IS_{a}':b for a,b in evalw(IS,vv).items()},**{f'OOS_{a}':b for a,b in evalw(OOS,vv).items()})
print(pd.DataFrame(rows).T.round(2).to_string())
# reverse: fit on 2023-2026, test on 2020-2022
IS2=dm[dm.index.year>=2023]; OOS2=dm[dm.index.year<=2022]; W2=schemes(IS2); b2=(IS2*W2['equal']).sum(1).std()
print('\nReverse check: fitted on 2023-2026, tested on 2020-2022:')
rows={}
for k,v in W2.items():
    sc=b2/(IS2*v).sum(1).std(); vv=v*sc; rows[k]=dict(**{f'OOS_{a}':b for a,b in evalw(OOS2,vv).items()})
print(pd.DataFrame(rows).T.round(2).to_string())
print('\nWeights fitted on 2023-2026:'); print(pd.DataFrame(W2).T.round(2).to_string())
# per-strategy scorecard, full sample
sc=pd.DataFrame({s:dict(sharpe=dm[s].mean()/dm[s].std()*np.sqrt(252),t=dm[s].mean()/dm[s].std()*np.sqrt(len(dm)),
     R_yr=dm[s].sum()/(len(dm)/252),DD=maxdd(dm[s].values),worst_yr=dm[s].groupby(dm.index.year).sum().min(),
     yrs_pos=(dm[s].groupby(dm.index.year).sum()>0).sum()) for s in S}).T
print('\nScorecard (full sample, daily):'); print(sc.round(2).sort_values('sharpe',ascending=False).to_string())
