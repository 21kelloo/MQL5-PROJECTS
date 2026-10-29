import re,html,json
import pandas as pd, numpy as np
s=open('/home/claude/ibs1/report.html',encoding='utf-8',errors='replace').read()
seg=s[s.find('>Deals<'):]
rows=re.findall(r'<tr[^>]*>(.*?)</tr>',seg,re.S)
num=lambda x: float(x.replace(' ','').replace('\xa0','')) if x.strip() else 0.0
deals=[]
for r in rows:
    c=[html.unescape(re.sub(r'<[^>]+>','',x)).strip() for x in re.findall(r'<td[^>]*>(.*?)</td>',r,re.S)]
    if len(c)!=13 or not re.match(r'\d{4}\.\d\d\.\d\d',c[0]): continue
    deals.append(dict(time=c[0],sym=c[2],type=c[3],dir=c[4],vol=num(c[5]),price=num(c[6]),comm=num(c[8]),swap=num(c[9]),profit=num(c[10]),cmt=c[12]))
op={}; T=[]
for d in deals:
    if d['dir']=='in': op.setdefault(d['sym'],[]).append(d)
    elif d['dir']=='out':
        want='buy' if d['type']=='sell' else 'sell'
        c=[o for o in op.get(d['sym'],[]) if o['type']==want]
        o=c[0]; op[d['sym']].remove(o)
        m=re.search(r'r=([\d.]+)',o['cmt']); ib=re.search(r'IBS([\d.]+)',o['cmt'])
        T.append(dict(open=o['time'],close=d['time'],sym=d['sym'],side='long' if o['type']=='buy' else 'short',vol=o['vol'],entry=o['price'],exit=d['price'],
            gross=d['profit'],swap=o['swap']+d['swap'],comm=o['comm']+d['comm'],net=d['profit']+o['swap']+d['swap']+o['comm']+d['comm'],
            risk=float(m.group(1)) if m else np.nan, ibs=float(ib.group(1)) if ib else np.nan, exitcmt=d['cmt']))
t=pd.DataFrame(T); t['open']=pd.to_datetime(t.open,format='%Y.%m.%d %H:%M:%S'); t['close']=pd.to_datetime(t.close,format='%Y.%m.%d %H:%M:%S')
t['R']=t.net/t.risk; t['yr']=t.open.dt.year
t['pts']=np.where(t.side=='long',t.exit-t.entry,t.entry-t.exit)
t['stop_pts']=t.risk/(t.vol*1.0)   # 1$/pt per lot assumed; checked below
t.to_pickle('/home/claude/ibs1/t.pkl')
print(len(deals),'deals',len(t),'trades; net',round(t.net.sum(),1),'unmatched open',sum(len(v) for v in op.values()))
print('gross/pts check (should be $ per point per lot):',(t.gross/t.pts/t.vol).describe()[['mean','min','max']].round(3).to_dict())
print(t.exitcmt.value_counts().head())
