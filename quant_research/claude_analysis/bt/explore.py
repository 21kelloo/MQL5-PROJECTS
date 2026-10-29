import json, numpy as np, pandas as pd
t=pd.DataFrame(json.load(open('bt/trades.json')))
t['open']=pd.to_datetime(t.open,format='%Y.%m.%d %H:%M:%S'); t['close']=pd.to_datetime(t.close,format='%Y.%m.%d %H:%M:%S')
t['dur_h']=(t.close-t.open).dt.total_seconds()/3600
sgn=np.where(t.side=='long',1,-1)
t['vpp']=np.where((t.exit-t.entry)!=0, t.gross/((t.exit-t.entry)*sgn), np.nan)  # $ per point
print(t.groupby('strat').agg(n=('net','size'),net=('net','sum'),avg=('net','mean'),win=('net',lambda x:(x>0).mean()),
     minl=('net','min'),maxw=('net','max'),medloss=('net',lambda x:x[x<0].median()),medwin=('net',lambda x:x[x>0].median()),
     dur=('dur_h','median'),cost=('cost','sum')))
print(t.groupby(['strat','side']).net.agg(['size','sum','mean']))
print('loss < -1650:',(t.net<-1650).sum(), t[t.net<-1650].strat.value_counts().to_dict())
print(t.sort_values('net').head(12)[['open','strat','sym','side','net','exitcmt','dur_h']])
print(t.exitcmt.str.split(' ').str[0].replace('', 'other').value_counts())
# risk sizing over time
t['yr']=t.open.dt.year
print(t.groupby(['yr']).net.agg(['size','sum']))
print(t.groupby(['strat','yr']).net.sum().unstack().round(0))
# typical loss per strategy by year
print(t[t.net<0].groupby(['strat','yr']).net.median().unstack().round(0))
