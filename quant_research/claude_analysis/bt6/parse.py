import re,html,json,sys
from collections import defaultdict
s=open('/home/claude/bt6/report.html',encoding='utf-8').read()
i=s.find('>Deals<'); seg=s[i:]
rows=re.findall(r'<tr[^>]*>(.*?)</tr>',seg,re.S)
deals=[]
num=lambda x: float(x.replace(' ','').replace('\xa0','')) if x.strip() not in ('',) else 0.0
for r in rows:
    c=[html.unescape(re.sub(r'<[^>]+>','',x)).strip() for x in re.findall(r'<td[^>]*>(.*?)</td>',r,re.S)]
    if len(c)!=13 or not re.match(r'\d{4}\.\d\d\.\d\d',c[0]): continue
    deals.append(dict(time=c[0],deal=int(c[1]),sym=c[2],type=c[3],dir=c[4],vol=num(c[5]) if c[5] else 0,price=num(c[6]) if c[6] else 0,
                      comm=num(c[8]),swap=num(c[9]),profit=num(c[10]),bal=num(c[11]),cmt=c[12]))
print('deals',len(deals))
from collections import Counter
print(Counter((d['type'],d['dir']) for d in deals))
open_=defaultdict(list); trades=[]; amb=0; unmatched=0
for d in deals:
    if d['dir']=='in':
        open_[d['sym']].append(d)
    elif d['dir']=='out':
        want='buy' if d['type']=='sell' else 'sell'
        cands=[o for o in open_[d['sym']] if o['type']==want and abs(o['vol']-d['vol'])<1e-9]
        if not cands:
            unmatched+=1; print('UNMATCHED',d); continue
        # disambiguate with SL/TP comment if possible later; FIFO
        if len(set(o['cmt'] for o in cands))>1: amb+=1
        o=cands[0]; open_[d['sym']].remove(o)
        net=d['profit']+d['comm']+o['comm']+d['swap']+o['swap']
        trades.append(dict(open=o['time'],close=d['time'],sym=d['sym'],side='long' if o['type']=='buy' else 'short',
             vol=o['vol'],entry=o['price'],exit=d['price'],strat=o['cmt'].split('_')[0],gross=d['profit'],
             cost=d['comm']+o['comm']+d['swap']+o['swap'],net=net,exitcmt=d['cmt']))
print('trades',len(trades),'ambiguous',amb,'unmatched',unmatched,'still open',sum(len(v) for v in open_.values()))
tot=sum(t['net'] for t in trades); print('net sum',round(tot,2))
print(Counter(t['strat'] for t in trades))
json.dump(trades,open('/home/claude/bt6/trades.json','w'))
