import numpy as np, pandas as pd, warnings; warnings.filterwarnings('ignore')
rng=np.random.default_rng(3)
t=pd.read_pickle('t.pkl'); S=['VB','NO','SD','GS','IB','RJ','NM']
days=pd.bdate_range('2020-01-01','2026-10-16')
def maxdd(x): eq=np.cumsum(x); return (np.maximum.accumulate(np.r_[0,eq])[1:]-eq).max()
# conservative daily series per strategy (losses booked on open day)
when=np.where(t.R<0,t.open,t.close)
dm=pd.DataFrame({'d':pd.to_datetime(when).normalize(),'s':t.strat,'R':t.R}).pivot_table(index='d',columns='s',values='R',aggfunc='sum').reindex(days).fillna(0)[S]
def met(D,w,mc=False):
    p=(D*pd.Series(w)[S]).sum(axis=1).values
    o=dict(R=p.sum(),DD=maxdd(p),sharpe=p.mean()/p.std()*np.sqrt(252))
    o['ret_dd']=o['R']/o['DD']
    if mc:
        nb=len(p)//5; bl=p[:nb*5].reshape(nb,5); o['mc95']=np.percentile([maxdd(bl[rng.integers(0,nb,nb)].ravel()) for _ in range(1500)],95); o['ret_mc']=o['R']/o['mc95']
    return o
H1=dm[dm.index.year<=2022]; H2=dm[dm.index.year>=2023]
# 1. scorecard
sc={}
for s in S:
    x=t[t.strat==s]; d=dm[s]
    sc[s]=dict(n=len(x),R=x.R.sum(),avgR=x.R.mean(),sharpe=d.mean()/d.std()*np.sqrt(252),
               sh_H1=H1[s].mean()/H1[s].std()*np.sqrt(252),sh_H2=H2[s].mean()/H2[s].std()*np.sqrt(252),
               DD=maxdd(d.values),worst_yr=d.groupby(d.index.year).sum().min(),yrs_pos=int((d.groupby(d.index.year).sum()>0).sum()))
print('SCORECARD (daily, 1R each)'); print(pd.DataFrame(sc).T.round(2).sort_values('sharpe',ascending=False).to_string())
# 2. marginal: +-0.5 on each, effect on Sharpe in each half (vol-neutral comparison via sharpe)
eq={s:1.0 for s in S}
b1,b2,ba=met(H1,eq)['sharpe'],met(H2,eq)['sharpe'],met(dm,eq)['sharpe']
print('\nMARGINAL: change in portfolio Sharpe if this one goes to 0.5x / 1.5x (others 1.0)')
rows={}
for s in S:
    r={}
    for m in (0.5,1.5):
        w=dict(eq); w[s]=m
        r[f'{m}x H1']=met(H1,w)['sharpe']-b1; r[f'{m}x H2']=met(H2,w)['sharpe']-b2; r[f'{m}x all']=met(dm,w)['sharpe']-ba
    rows[s]=r
print(pd.DataFrame(rows).T.round(3).to_string())
dm.to_pickle('dm.pkl')
