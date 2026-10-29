import re,html,pandas as pd
from collections import defaultdict,Counter
def num(x):
    x=x.replace(' ','').replace('\xa0',''); return float(x) if x else 0.0
def table(seg):
    for r in re.findall(r'<tr[^>]*>(.*?)</tr>',seg,re.S):
        yield [html.unescape(re.sub(r'<[^>]+>','',x)).strip() for x in re.findall(r'<td[^>]*>(.*?)</td>',r,re.S)]
s=open('rep.html',encoding='utf-8').read(); i=s.find('>Orders<'); j=s.find('>Deals<')
orders={}
for c in table(s[i:j]):
    if len(c)==11 and re.match(r'\d{4}\.',c[0]): orders[int(c[1])]=dict(sl=c[6],tp=c[7])
deals=[]
for c in table(s[j:]):
    if len(c)!=13 or not re.match(r'\d{4}\.',c[0]) or c[3] not in('buy','sell'): continue
    deals.append(dict(time=pd.Timestamp(c[0].replace('.','-')),sym=c[2],type=c[3],dir=c[4],vol=num(c[5]),price=num(c[6]),
                      order=int(c[7]),comm=num(c[8]),swap=num(c[9]),profit=num(c[10]),cmt=c[12]))
op=defaultdict(list); tr=[]; how=Counter()
def f(x): 
    try: return float(x)
    except: return None
for d in deals:
    if d['dir']=='in':
        o=orders.get(d['order'],{}); d['sl']=f(o.get('sl','')); d['tp']=f(o.get('tp',''))
        m=re.search(r'r=([\d.]+)',d['cmt']); d['risk']=float(m.group(1)) if m else float('nan'); d['strat']=d['cmt'][:2]
        op[d['sym']].append(d); continue
    want='buy' if d['type']=='sell' else 'sell'
    c=[o for o in op[d['sym']] if o['type']==want and abs(o['vol']-d['vol'])<1e-9]
    if len(c)>1 and len(set(o['strat'] for o in c))>1:
        how['ambig']+=1
        x=d['price']; m=re.match(r'(sl|tp) ([\d.]+)',d['cmt']); lvl=float(m.group(2)) if m else None
        def score(o):
            buy=o['type']=='buy'
            if lvl is not None:
                if o['tp'] and abs(o['tp']-lvl)<1e-6: return 0
                if o['sl'] and abs(o['sl']-lvl)<1e-6: return 0
                # trailing stop beyond entry -> only Donchian trails
                if o['strat']=='DC' and ((buy and lvl>o['price']) or (not buy and lvl<o['price'])): return 1
                return 5
            return 3
        c=sorted(c,key=score)
    if not c: print('UNMATCHED',d); continue
    o=c[0]; op[d['sym']].remove(o)
    net=d['profit']+d['comm']+o['comm']+d['swap']+o['swap']
    tr.append(dict(open=o['time'],close=d['time'],sym=d['sym'],strat=o['strat'],side='L' if o['type']=='buy' else 'S',vol=o['vol'],
                   entry=o['price'],exit=d['price'],risk=o['risk'],gross=d['profit'],cost=d['comm']+o['comm']+d['swap']+o['swap'],net=net,exitcmt=d['cmt']))
t=pd.DataFrame(tr); t['R']=t.net/t.risk; t['yr']=t.close.dt.year
t['stop']=t.risk/(t.gross.abs()/(t.exit-t.entry).abs()).replace(float('inf'),float('nan'))
t.to_pickle('t.pkl'); print(how, 'open left',sum(len(v) for v in op.values()))
print(t.groupby('strat').agg(n=('R','size'),R=('R','sum'),avg=('R','mean'),win=('R',lambda r:(r>0).mean()),risk=('risk','median'),cost=('cost','mean')).round(3))
print('net check', round(t.net.sum(),2))
