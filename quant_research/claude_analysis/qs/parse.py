import re,html,pandas as pd,numpy as np,sys
from collections import defaultdict
def num(x):
    x=x.replace(' ','').replace('\xa0',''); return float(x) if x else 0.0
def table(seg):
    for r in re.findall(r'<tr[^>]*>(.*?)</tr>',seg,re.S):
        yield [html.unescape(re.sub(r'<[^>]+>','',x)).strip() for x in re.findall(r'<td[^>]*>(.*?)</td>',r,re.S)]
def parse(fn):
    s=open(fn,encoding='utf-8').read(); j=s.find('>Deals<')
    deals=[]
    for c in table(s[j:]):
        if len(c)!=13 or not re.match(r'\d{4}\.',c[0]) or c[3] not in('buy','sell'): continue
        deals.append(dict(time=pd.Timestamp(c[0].replace('.','-')),sym=c[2],type=c[3],dir=c[4],vol=num(c[5]),price=num(c[6]),
                          comm=num(c[8]),swap=num(c[9]),profit=num(c[10]),cmt=c[12]))
    op=defaultdict(list); tr=[]; amb=0
    for d in deals:
        if d['dir']=='in':
            m=re.search(r'r=([\d.]+)',d['cmt']); d['risk']=float(m.group(1)) if m else np.nan; d['tag']=d['cmt'].split(' ')[0]
            op[d['sym']].append(d); continue
        c=[o for o in op[d['sym']] if o['type']!=d['type'] and abs(o['vol']-d['vol'])<1e-9]
        if len(set(o['tag'] for o in c))>1: amb+=1
        if not c: continue
        o=c[0]; op[d['sym']].remove(o)
        tr.append(dict(open=o['time'],close=d['time'],sym=d['sym'],tag=o['tag'],strat=o['tag'].split('_')[0],entry=o['price'],exit=d['price'],
                       risk=o['risk'],gross=d['profit'],net=d['profit']+d['comm']+o['comm']+d['swap']+o['swap'],swap=d['swap']+o['swap'],exitcmt=d['cmt']))
    t=pd.DataFrame(tr); t['R']=t.net/t.risk; return t,amb
stops={1:1.0,2:1.5,3:3.0,4:2.5,5:2.0,6:3.5,7:4.0}
allt={}
for k,st in sorted(stops.items(),key=lambda x:x[1]):
    t,amb=parse(f'r{k}.html'); t['stopATR']=st; allt[st]=t
    print(f'stop {st}: trades {len(t)} ambiguous {amb} first trade {t.open.min().date()} | R {t.R.sum():.1f} avg {t.R.mean():.3f} | worst trade {t.R.min():.2f}R | swap total {t.swap.sum()/1000:.1f}R')
pd.to_pickle(allt,'allt.pkl')
