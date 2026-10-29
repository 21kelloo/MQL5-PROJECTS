import pandas as pd, numpy as np
from scipy import stats
t=pd.read_pickle('t.pkl')
t['stop']=t.exitcmt.str.startswith('sl')
def st(x,col='R'):
    v=x[col].values
    w=v[v>0].sum(); l=-v[v<0].sum(); tt,p=stats.ttest_1samp(v,0) if len(v)>2 else (np.nan,np.nan)
    eq=np.cumsum(v); dd=(np.maximum.accumulate(np.r_[0,eq])[1:]-eq).max()
    return dict(n=len(v),mean=round(v.mean(),3),PF=round(w/l,2) if l>0 else np.inf,win=round((v>0).mean(),3),sum=round(v.sum(),1),maxDD=round(dd,1),t=round(tt,2),p=round(p,4),stops=int(x.stop.sum()))
print('ALL $',st(t,'net')); print('ALL R',st(t))
for k,g in t.groupby(['sym','side']): print(k,st(g))
print('\nby year R'); print(t.pivot_table(index='yr',columns=['sym','side'],values='R',aggfunc='sum').round(1))
print('\nby year $'); print(t.groupby('yr').net.sum().round(0).to_dict())
print('\nrisk $ per trade by sym/year'); print(t.pivot_table(index='yr',columns='sym',values='risk',aggfunc='median').round(0))
print('\nstopped trades'); print(t[t.stop][['open','sym','side','R','net','risk']])
print('\nworst 10 R'); print(t.nsmallest(10,'net')[['open','close','sym','side','net','R','risk','ibs']])
# hold
t['hold']=(t.close-t.open).dt.total_seconds()/86400
print('\nhold days',t.hold.describe().round(2).to_dict())
# halves
h=len(t)//2; print('\nhalves',st(t.iloc[:h]),st(t.iloc[h:]))
# MA filter check: shorts in up-trend? entries by IBS
print(t.groupby(['sym','side']).ibs.describe()[['mean','min','max']])
