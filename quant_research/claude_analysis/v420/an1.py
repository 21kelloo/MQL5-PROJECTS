import numpy as np, pandas as pd, json
rng=np.random.default_rng(11)
t=pd.read_pickle('tf.pkl').sort_values('open').reset_index(drop=True)
t['yr']=t.close.dt.year
t['pts']=(t.exit-t.entry).abs()
t['vpp']=(t.gross.abs()/t.pts).where(t.pts>0)
t.loc[t.vpp.isna(),'vpp']=t.groupby(['sym','strat']).vpp.transform('median')
t['stop']=t.risk/t.vpp
t.to_pickle('t.pkl')
S=['VB','NO','SD','GS','IB','RJ']
def stats(r):
    r=np.asarray(r); w=r[r>0].sum(); l=-r[r<0].sum()
    se=r.std(ddof=1)/np.sqrt(len(r)); tt=r.mean()/se
    # bootstrap p-value (mean<=0)
    bs=rng.choice(r,(4000,len(r))).mean(1); p=(bs<=0).mean()
    eq=np.cumsum(r); dd=(np.maximum.accumulate(np.r_[0,eq])[1:]-eq).max()
    return dict(n=len(r),R=r.sum(),avg=r.mean(),pf=w/l,win=(r>0).mean(),t=tt,p=max(p,1/4000),dd=dd)
print('=== per strategy (R, $1000 = 1R) ===')
rows={}
for s in S:
    x=t[t.strat==s]; h=len(x)//2
    d=stats(x.R); d['h1']=x.R.iloc[:h].sum(); d['h2']=x.R.iloc[h:].sum()
    yr=x.groupby('yr').R.sum(); d.update({f'y{y}':v for y,v in yr.items()})
    rows[s]=d
P=pd.DataFrame(rows).T; pd.set_option('display.width',250); print(P.round(3).to_string())
# daily series by strategy (by close day)
days=pd.bdate_range(t.open.min().normalize(),t.close.max().normalize())
dm=t.pivot_table(index=t.close.dt.normalize(),columns='strat',values='R',aggfunc='sum').reindex(days).fillna(0)[S]
print('\n=== daily correlation ==='); print(dm.corr().round(2))
wk=dm.resample('W').sum(); print('\n=== weekly correlation ==='); print(wk.corr().round(2))
dm.to_pickle('dm.pkl')
