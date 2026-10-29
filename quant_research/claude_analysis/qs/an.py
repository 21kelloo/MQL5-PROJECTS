import numpy as np, pandas as pd, warnings; warnings.filterwarnings('ignore')
rng=np.random.default_rng(2)
allt=pd.read_pickle('allt.pkl')
days=pd.bdate_range('2020-01-01','2026-10-31')
def maxdd(x): eq=np.cumsum(x); return (np.maximum.accumulate(np.r_[0,eq])[1:]-eq).max()
sh=lambda a: a.mean()/a.std()*np.sqrt(252) if a.std()>0 else 0
def daily(t,col='R'):
    when=np.where(t[col]<0,t.open,t.close)
    return pd.Series(t[col].values,index=pd.to_datetime(when).normalize()).groupby(level=0).sum().reindex(days).fillna(0)
OOS=pd.Timestamp('2024-04-01')
print('=== BY STOP (all 12 combos together, 1R each) ===')
rows={}
for st,t in sorted(allt.items()):
    d=daily(t); v=d.values; is_=d[d.index<OOS]; oos=d[d.index>=OOS]
    rows[st]=dict(trades=len(t),R=v.sum(),avgR=t.R.mean(),PF=t.R[t.R>0].sum()/-t.R[t.R<0].sum(),DD=maxdd(v),ret_dd=v.sum()/maxdd(v),sharpe=sh(v),
                  R_IS=is_.sum(),sh_IS=sh(is_.values),R_OOS=oos.sum(),sh_OOS=sh(oos.values),worst_day=v.min())
print(pd.DataFrame(rows).T.round(2).to_string())
for st in (1.0,2.0,3.0):
    t=allt[st]
    print(f'\n--- stop {st}: by MARKET (exact) ---')
    for sym,x in t.groupby('sym'):
        d=daily(x); print(f'  {sym:6} n {len(x):4}  R {x.R.sum():6.1f}  avg {x.R.mean():+.3f}  PF {x.R[x.R>0].sum()/-x.R[x.R<0].sum():.2f}  sharpe {sh(d.values):.2f}  IS {d[d.index<OOS].sum():6.1f}  OOS {d[d.index>=OOS].sum():6.1f}  DD {maxdd(d.values):5.1f}')
    print(f'--- stop {st}: by STRATEGY (approximate) ---')
    for s,x in t.groupby('strat'):
        d=daily(x); print(f'  {s:4} n {len(x):4}  R {x.R.sum():6.1f}  avg {x.R.mean():+.3f}  win {(x.R>0).mean():.0%}  sharpe {sh(d.values):.2f}  IS {d[d.index<OOS].sum():6.1f}  OOS {d[d.index>=OOS].sum():6.1f}  DD {maxdd(d.values):5.1f}')
    print('  years:', t.groupby(t.close.dt.year).R.sum().round(1).to_dict())
