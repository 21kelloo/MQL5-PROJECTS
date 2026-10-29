import numpy as np, pandas as pd, warnings; warnings.filterwarnings('ignore')
rng=np.random.default_rng(11)
t=pd.read_pickle('t.pkl').sort_values('open').reset_index(drop=True)
S=['NO','RJ','GS','VB','NM','IB','SD','RB','DC','AC']
W=dict(VB=1,NO=1.5,SD=.5,GS=1,IB=1.5,RJ=1,NM=.5,RB=1,DC=1,AC=.5)
days=pd.bdate_range('2020-01-01','2026-10-23')
def maxdd(x): eq=np.cumsum(x); return (np.maximum.accumulate(np.r_[0,eq])[1:]-eq).max()
sh=lambda a: a.mean()/a.std()*np.sqrt(252) if a.std()>0 else 0
when=np.where(t.R<0,t.open,t.close)                       # conservative: losses booked on entry day
dm=pd.DataFrame({'d':pd.to_datetime(when).normalize(),'s':t.strat,'R':t.R}).pivot_table(index='d',columns='s',values='R',aggfunc='sum').reindex(days).fillna(0)[S]
dm.to_pickle('dm.pkl')
H1=dm.index.year<=2022
print('=== 1. SCORECARD (1R each, conservative daily) ===')
sc={}
for s in S:
    x=t[t.strat==s]; d=dm[s]; y=d.groupby(d.index.year).sum()
    pre=d[d.index<'2026-01-01']; exp26=pre.mean()*len(d['2026'])
    sc[s]=dict(n=len(x),R=x.R.sum(),avg=x.R.mean(),PF=x.R[x.R>0].sum()/-x.R[x.R<0].sum(),win=(x.R>0).mean(),
               sharpe=sh(d.values),sh_H1=sh(d[H1].values),sh_H2=sh(d[~H1].values),DD=maxdd(d.values),
               worst_yr=y.min(),yrs_pos=f"{(y>0).sum()}/{len(y)}",R26=y.get(2026,0),exp26=exp26)
print(pd.DataFrame(sc).T.round(2).to_string())
print('\n=== 2. CORRELATION (daily) ==='); print(dm.corr().round(2).to_string())
P=(dm*pd.Series(W)).sum(axis=1)
tail=P<=P.quantile(0.05)
print('\nTail: share of the worst 5% portfolio days on which each strategy also lost:'); print((dm[tail]<0).mean().round(2).to_dict())
print('\n=== 3. PORTFOLIO (recommended weights) ===')
v=P.values; nb=len(v)//5; bl=v[:nb*5].reshape(nb,5)
mc=np.array([maxdd(bl[rng.integers(0,nb,nb)].ravel()) for _ in range(3000)])
yrs=np.array([v[rng.integers(0,len(v),252)].sum() for _ in range(20000)])
m=P.resample('ME').sum(); y=P.resample('YE').sum()
eq=np.cumsum(v); pk=np.maximum.accumulate(eq); uw=0; best=0
for e,p_ in zip(eq,pk): uw = 0 if e>=p_ else uw+1; best=max(best,uw)
ddend=np.argmax(pk-eq); ddstart=np.argmax(eq[:ddend+1])
print(dict(R=round(v.sum(),1),R_per_yr=round(v.sum()/6.8,1),maxDD=round(maxdd(v),1),dd_from=str(P.index[ddstart].date()),dd_to=str(P.index[ddend].date()),
           mc50=round(np.median(mc),1),mc95=round(np.percentile(mc,95),1),mc99=round(np.percentile(mc,99),1),sharpe=round(sh(v),2),sh_H1=round(sh(v[H1]),2),sh_H2=round(sh(v[~H1]),2),
           worst_day=round(v.min(),2),worst_week=round(P.resample('W').sum().min(),1),worst_month=round(m.min(),1),neg_months=f"{(m<0).mean():.0%}",
           p_losing_year=f"{(yrs<0).mean():.1%}",longest_underwater_days=best))
print('years', y.round(1).to_dict() if False else {k.year:round(v_,1) for k,v_ in y.items()})
# risk contribution (variance share)
w=pd.Series(W); C=dm.cov()*np.outer(w,w); rc=(C.sum(axis=1)/C.values.sum())
pc=(dm*w).sum()/P.sum()
print('\nShare of risk (variance) vs share of profit:'); print(pd.DataFrame({'risk_share':rc,'profit_share':pc}).round(3).T.to_string())
cls={'Gold':['SD','GS','DC','AC'],'Nasdaq':['VB','NO','NM'],'US idx (IBS)':['IB'],'USDJPY':['RJ'],'DAX':['RB']}
print('By market:', {k:f"risk {rc[v_].sum():.0%} / profit {pc[v_].sum():.0%}" for k,v_ in cls.items()})
print('\n=== 4. REMOVE-ONE (Sharpe, profit/MC95-proxy) ===')
base_sh=sh(v)
for s in S:
    w2=dict(W); w2.pop(s); v2=(dm[list(w2)]*pd.Series(w2)).sum(axis=1).values
    print(f'  without {s}: sharpe {sh(v2):.2f} ({sh(v2)-base_sh:+.2f}) | H1 {sh(v2[H1])-sh(v[H1]):+.2f} H2 {sh(v2[~H1])-sh(v[~H1]):+.2f} | R {v2.sum():.0f} DD {maxdd(v2):.1f}')
print('\n=== 5. MARGINAL WEIGHT CHECK (Sharpe change in each half at 0.5x / 1.5x of current) ===')
for s in S:
    out=[]
    for f in (0.5,1.5):
        w2=dict(W); w2[s]=W[s]*f; v2=(dm*pd.Series(w2)).sum(axis=1).values
        out.append(f'{f}x: H1 {sh(v2[H1])-sh(v[H1]):+.3f} H2 {sh(v2[~H1])-sh(v[~H1]):+.3f}')
    print(f'  {s} (now {W[s]}): '+' | '.join(out))
