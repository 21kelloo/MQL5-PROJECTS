import pandas as pd, numpy as np
from scipy import stats
t=pd.read_pickle('t.pkl'); rng=np.random.default_rng(3)
def dd(v): eq=np.cumsum(v); return (np.maximum.accumulate(np.r_[0,eq])[1:]-eq).max()
yrs=(t.close.max()-t.open.min()).days/365.25
for name,x in [('both sides',t),('long only',t[t.side=='long']),('US500 only',t[t.sym=='US500']),('USTEC only',t[t.sym=='USTEC'])]:
    x=x.sort_values('close'); v=x.R.values
    print(f"{name:12s} n {len(v)} sumR {v.sum():5.1f} R/yr {v.sum()/yrs:4.2f} maxDD {dd(v):4.1f} ret/DD {v.sum()/dd(v):4.1f} p {stats.ttest_1samp(v,0).pvalue:.4f}")
# same-day pairs
k=t.groupby([t.open.dt.date,'side']).sym.nunique(); print('entries where both indices entered together:',round((k==2).sum()*2/len(t),2))
# slippage stress: extra points per side
for s500,stec in [(0.5,1),(1,2),(2,4)]:
    slip=np.where(t.sym=='US500',s500,stec)*2*t.vol/t.risk
    v=(t.R-slip).values; print(f"extra slip US500 {s500} / USTEC {stec} pts per side: mean R {v.mean():.3f} sum {v.sum():.1f} p {stats.ttest_1samp(v,0).pvalue:.3f}")
# breakeven slip in USTEC-equivalent ATR-fraction: solve per symbol
for s in ['US500','USTEC']:
    x=t[t.sym==s]; be=x.R.sum()/ (2*x.vol/x.risk).sum(); print(s,'breakeven extra slippage per side (points):',round(be,1),' median stop pts',round((x.risk/x.vol).median(),0))
# MC: shuffle trade order 5000x
v=t.sort_values('close').R.values; mc=[dd(rng.permutation(v)) for _ in range(5000)]
print('MC maxDD R: median',round(np.median(mc),1),'p95',round(np.percentile(mc,95),1),'actual',round(dd(v),1))
# bootstrap year: P(losing year), n trades/yr
n=int(round(len(v)/yrs)); yrsum=[rng.choice(v,n).sum() for _ in range(20000)]
print('trades/yr',n,'P(losing year)',round(np.mean(np.array(yrsum)<0),3),'median year R',round(np.median(yrsum),1))
# correlation with main portfolio (bt5) by close date
p=pd.read_pickle('/home/claude/bt5/t.pkl')
pd_=p.groupby([p.close.dt.normalize(),'strat']).R.sum().unstack().fillna(0)
ib=t.groupby(t.close.dt.normalize()).R.sum().rename('IBS')
D=pd_.join(ib,how='outer').fillna(0); D=D[(D.index>=t.open.min().normalize())&(D.index<=min(t.close.max(),p.close.max()))]
D['PORT']=D[['GS','NO','SD','VB']].sum(1)
print('\ndaily corr with IBS:',D.corr()['IBS'].round(2).to_dict())
# weekly corr
W=D.resample('W').sum(); print('weekly corr with IBS:',W.corr()['IBS'].round(2).to_dict())
for w in [0,0.5,1.0,2.0]:
    c=(D.PORT+w*D.IBS).values; print(f"portfolio + IBS x{w}: sumR {c.sum():6.1f} maxDD {dd(c):5.1f} ret/DD {c.sum()/dd(c):5.2f} worst day {c.min():.1f}")
