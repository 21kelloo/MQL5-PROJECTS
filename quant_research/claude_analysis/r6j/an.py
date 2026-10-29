import pandas as pd, numpy as np
from scipy import stats
t=pd.read_pickle('t.pkl').sort_values('close').reset_index(drop=True); rng=np.random.default_rng(5)
t['stop']=t.exitcmt.str.startswith('sl'); t['vpp']=t.gross/(t.pts*t.vol); t['vpp']=t.vpp.where(np.isfinite(t.vpp)&(t.pts.abs()>1e-6),np.nan).fillna(100000/t.entry)
t['stop_pips']=t.risk/(t.vol*t.vpp)/0.01
def dd(v): eq=np.cumsum(v); return (np.maximum.accumulate(np.r_[0,eq])[1:]-eq).max()
def st(x):
    v=x.R.values; w=v[v>0].sum(); l=-v[v<0].sum()
    return dict(n=len(v),mean=round(v.mean(),3),PF=round(w/l,2),win=round((v>0).mean(),3),sumR=round(v.sum(),1),DD=round(dd(v),1),p=round(stats.ttest_1samp(v,0).pvalue,5))
yrs=(t.close.max()-t.open.min()).days/365.25
print('ALL',st(t),'R/yr',round(t.R.sum()/yrs,1))
for k,g in t.groupby('side'): print(k,st(g))
for k,g in t.groupby('stop'): print('stopped' if k else 'auto close',st(g))
print('\nby year'); print(t.groupby(t.close.dt.year).apply(lambda g: pd.Series(st(g))).T)
h=len(t)//2; print('\nhalves',st(t.iloc[:h]),'\n      ',st(t.iloc[h:]))
print('\nstop pips',t.stop_pips.describe()[['25%','50%','75%']].round(1).to_dict(),'| spread cost share est (1 pip RT / stop):',round((1/t.stop_pips).median(),3))
# top trades dependence
v=t.R.sort_values(ascending=False).values
for k in [5,10,20]: print(f'remove top {k}: sumR {v[k:].sum():.1f} mean {v[k:].mean():.3f}')
print('largest R',v[:5].round(2))
# slippage stress pips per side
for s in [0.2,0.5,1.0]:
    vv=(t.R-2*s*0.01*t.vol*t.vpp/t.risk).values; print(f'extra slip {s} pip/side: mean {vv.mean():.3f} sum {vv.sum():.1f} p {stats.ttest_1samp(vv,0).pvalue:.4f}')
be=t.R.sum()/(2*0.01*t.vol*t.vpp/t.risk).sum(); print('breakeven extra slippage pips/side',round(be,2))
# MC
mc=[dd(rng.permutation(t.R.values)) for _ in range(5000)]; print('MC DD R median',round(np.median(mc),1),'p95',round(np.percentile(mc,95),1),'actual',round(dd(t.R.values),1))
n=int(round(len(t)/yrs)); ys=[rng.choice(t.R.values,n).sum() for _ in range(20000)]; print('trades/yr',n,'P(losing yr)',round(np.mean(np.array(ys)<0),3),'median yr R',round(np.median(ys),1),'p5',round(np.percentile(ys,5),1))
# skip 30% of trades
sk=[rng.choice(t.R.values,int(len(t)*0.7),replace=False).sum() for _ in range(3000)]; print('skip30% min sumR',round(min(sk),1))
# streak
l=0;m=0
for r in t.R.values:
    l=l+1 if r<0 else 0; m=max(m,l)
print('max losing streak',m)
# correlation with portfolio & IBS
p=pd.read_pickle('/home/claude/bt5/t.pkl'); ib=pd.read_pickle('/home/claude/ibs1/t.pkl')
D=p.groupby([p.close.dt.normalize(),'strat']).R.sum().unstack().fillna(0)
D=D.join(t.groupby(t.close.dt.normalize()).R.sum().rename('R6J'),how='outer').join(ib.groupby(ib.close.dt.normalize()).R.sum().rename('IBS'),how='outer').fillna(0)
D=D[(D.index>=t.open.min().normalize())&(D.index<=min(t.close.max(),p.close.max()))]
D['PORT']=D[['GS','NO','SD','VB']].sum(axis=1)
print('\ndaily corr R6J:',D.corr()['R6J'].round(2).to_dict())
print('weekly corr R6J:',D.resample('W').sum().corr()['R6J'].round(2).to_dict())
for lab,c in [('portfolio',D.PORT),('portfolio+6J',D.PORT+D.R6J),('portfolio+6J+IBS',D.PORT+D.R6J+D.IBS),('portfolio(SD half)+6J+IBS',D.PORT-0.5*D.SD+D.R6J+D.IBS)]:
    c=c.values; print(f"{lab:28s} sumR {c.sum():6.1f} maxDD {dd(c):5.1f} ret/DD {c.sum()/dd(c):5.2f} worst day {c.min():.1f}")
