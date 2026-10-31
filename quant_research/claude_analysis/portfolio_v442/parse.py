import re,html,pandas as pd
from collections import defaultdict,Counter
def num(x):
    x=x.replace(' ','').replace('\xa0',''); return float(x) if x else 0.0
def fl(x):
    try: return float(x)
    except: return None
def table(seg):
    for r in re.findall(r'<tr[^>]*>(.*?)</tr>',seg,re.S):
        yield [html.unescape(re.sub(r'<[^>]+>','',x)).strip() for x in re.findall(r'<td[^>]*>(.*?)</td>',r,re.S)]
s=open('rep.html',encoding='utf-8').read(); i=s.find('>Orders<'); j=s.find('>Deals<')
orders={}
for c in table(s[i:j]):
    if len(c)==11 and re.match(r'\d{4}\.',c[0]): orders[int(c[1])]=dict(sl=fl(c[6]),tp=fl(c[7]))
deals=[]
for c in table(s[j:]):
    if len(c)!=13 or not re.match(r'\d{4}\.',c[0]) or c[3] not in('buy','sell'): continue
    deals.append(dict(time=pd.Timestamp(c[0].replace('.','-')),sym=c[2],type=c[3],dir=c[4],vol=num(c[5]),price=num(c[6]),
                      order=int(c[7]),comm=num(c[8]),swap=num(c[9]),profit=num(c[10]),cmt=c[12]))
TRAIL={'NM','DC'}
# EA time exits in server minutes (server = CT+8 normally; allow +-60 for DST gaps)
TIMEX={'RG':[20*60,19*60+55],'VB':[(22*60+30)],'NO':[(22*60+30)],'IB':[(22*60+55)],'RJ':[20*60,19*60+55],'RB':[18*60]}
op=defaultdict(list); tr=[]; how=Counter()
for d in deals:
    if d['dir']=='in':
        o=orders.get(d['order'],{}); d['sl']=o.get('sl'); d['tp']=o.get('tp')
        m=re.search(r'r=([\d.]+)',d['cmt']); d['risk']=float(m.group(1)) if m else float('nan'); d['strat']=d['cmt'].split('_')[0]
        op[d['sym']].append(d); continue
    want='buy' if d['type']=='sell' else 'sell'
    c=[o for o in op[d['sym']] if o['type']==want and abs(o['vol']-d['vol'])<1e-9]
    if len(c)>1 and len(set(o['strat'] for o in c))>1:
        how['ambig']+=1
        m=re.match(r'(sl|tp) ([\d.]+)',d['cmt']); lvl=float(m.group(2)) if m else None
        hm=d['time'].hour*60+d['time'].minute
        def score(o):
            buy=o['type']=='buy'
            if lvl is not None:
                if o['tp'] is not None and abs(o['tp']-lvl)<1e-6: return 0
                if o['sl'] is not None and abs(o['sl']-lvl)<1e-6: return 0
                if o['strat'] in TRAIL and ((buy and lvl>=o['price']) or (not buy and lvl<=o['price'])): return 1
                if o['strat'] in TRAIL: return 2
                return 6
            # EA close: match time-exit schedules
            for st,ts in TIMEX.items():
                if o['strat']==st and any(min(abs(hm-x),abs(hm-x+60),abs(hm-x-60))<=20 for x in ts): return 0
            return 4 if o['strat'] in ('NM','DC','AC','GS') else 3
        c=sorted(c,key=score)
    if not c: how['unmatched']+=1; continue
    o=c[0]; op[d['sym']].remove(o)
    net=d['profit']+d['comm']+o['comm']+d['swap']+o['swap']
    tr.append(dict(open=o['time'],close=d['time'],sym=d['sym'],strat=o['strat'],side='L' if o['type']=='buy' else 'S',vol=o['vol'],
                   entry=o['price'],exit=d['price'],risk=o['risk'],gross=d['profit'],net=net,exitcmt=d['cmt']))
t=pd.DataFrame(tr); t['R']=t.net/t.risk; t['yr']=t.close.dt.year
t.to_pickle('t.pkl'); print(how,'left open',sum(len(v) for v in op.values()),'net',round(t.net.sum(),2))
g=t.groupby('strat').agg(n=('R','size'),R=('R','sum'),avg=('R','mean'),win=('R',lambda r:(r>0).mean()),risk=('risk','median'))
# standalone references
ref={}

print(g.round(3).to_string())
