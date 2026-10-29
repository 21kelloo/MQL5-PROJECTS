import numpy as np, pandas as pd, warnings; warnings.filterwarnings('ignore')
rng=np.random.default_rng(8)
p=pd.read_pickle('/home/claude/v430/t.pkl')[['open','close','sym','strat','R']]
n=pd.read_pickle('t.pkl'); n=n[n.close<='2026-10-15 23:59'][['open','close','sym','strat','R']]
# AC capped at k simultaneous positions
def cap(x,k):
    x=x.sort_values('open'); keep=[]; opn=[]
    for i,r in x.iterrows():
        opn=[c for c in opn if c>r.open]
        if len(opn)<k: keep.append(i); opn.append(r.close)
    return x.loc[keep]
ac=n[n.strat=='AC']
extra=[]
for k in (1,2,3):
    y=cap(ac,k).copy(); y['strat']=f'AC{k}'; extra.append(y)
t=pd.concat([p,n]+extra).reset_index(drop=True)
days=pd.bdate_range('2020-01-01','2026-10-16')
def maxdd(x): eq=np.cumsum(x); return (np.maximum.accumulate(np.r_[0,eq])[1:]-eq).max()
when=np.where(t.R<0,t.open,t.close)
dm=pd.DataFrame({'d':pd.to_datetime(when).normalize(),'s':t.strat,'R':t.R}).pivot_table(index='d',columns='s',values='R',aggfunc='sum').reindex(days).fillna(0)
core=['VB','NO','SD','GS','IB','RJ','NM']
print('daily corr of new ones with portfolio:'); print(dm.corr().loc[['AC','DC','RB'],core+['AC','DC','RB']].round(2).to_string())
print('weekly corr:'); print(dm.resample('W').sum().corr().loc[['AC','DC','RB'],core].round(2).to_string())
base=dict(VB=1,NO=1.5,SD=.5,GS=1,IB=1.5,RJ=1,NM=.5)
V={'7 strats (current)':base,
   '+ RB 1.0':dict(base,RB=1),
   '+ DC 1.0':dict(base,DC=1),
   '+ AC 1.0 (all trades)':dict(base,AC=1),
   '+ AC 0.5 (all trades)':dict(base,AC=.5),
   '+ AC 1.0 max 1 open':dict(base,AC1=1),
   '+ AC 1.0 max 2 open':dict(base,AC2=1),
   '+ AC 0.5 max 3 open':dict(base,AC3=.5),
   '+ RB + DC + AC 0.5 max 3':dict(base,RB=1,DC=1,AC3=.5),
   '+ RB + DC':dict(base,RB=1,DC=1)}
H1=dm.index.year<=2022
rows={}
for k,w in V.items():
    s=(dm[list(w)]*pd.Series(w)).sum(axis=1); v=s.values
    nb=len(v)//5; bl=v[:nb*5].reshape(nb,5); mc=np.percentile([maxdd(bl[rng.integers(0,nb,nb)].ravel()) for _ in range(1500)],95)
    sh=lambda a: a.mean()/a.std()*np.sqrt(252)
    rows[k]=dict(R=v.sum(),DD=maxdd(v),mc95=mc,ret_mc95=v.sum()/mc,sharpe=sh(v),sh_H1=sh(v[H1]),sh_H2=sh(v[~H1]),worst_day=v.min(),days_lt4=(v<-4).sum())
O=pd.DataFrame(rows).T; pd.set_option('display.width',250); print(O.round(2).to_string())
dm.to_pickle('dm.pkl')
