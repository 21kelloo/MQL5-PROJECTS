import re,html,sys,pickle
from collections import defaultdict,Counter
import pandas as pd
def num(x):
    x=x.replace(' ','').replace('\xa0','')
    return float(x) if x not in ('',) else 0.0
def table(seg):
    for r in re.findall(r'<tr[^>]*>(.*?)</tr>',seg,re.S):
        yield [html.unescape(re.sub(r'<[^>]+>','',x)).strip() for x in re.findall(r'<td[^>]*>(.*?)</td>',r,re.S)]
def parse(fn):
    s=open(fn,encoding='utf-8').read()
    i=s.find('>Orders<'); j=s.find('>Deals<')
    orders={}
    for c in table(s[i:j]):
        if len(c)==11 and re.match(r'\d{4}\.',c[0]): orders[int(c[1])]=dict(sl=c[6],tp=c[7],cmt=c[10],type=c[3])
    deals=[]
    for c in table(s[j:]):
        if len(c)!=13 or not re.match(r'\d{4}\.',c[0]) or c[3] not in('buy','sell'): continue
        deals.append(dict(time=pd.Timestamp(c[0].replace('.','-')),sym=c[2],type=c[3],dir=c[4],vol=num(c[5]),price=num(c[6]),
                          order=int(c[7]),comm=num(c[8]),swap=num(c[9]),profit=num(c[10]),cmt=c[12]))
    openp=defaultdict(list); trades=[]; how=Counter()
    for d in deals:
        if d['dir']=='in':
            o=orders.get(d['order'],{}); d['sl']=o.get('sl',''); d['tp']=o.get('tp','')
            m=re.search(r'r=([\d.]+)',d['cmt']); d['risk']=float(m.group(1)) if m else float('nan')
            d['strat']=d['cmt'].split('_')[0]
            openp[d['sym']].append(d); continue
        want='buy' if d['type']=='sell' else 'sell'
        c=[o for o in openp[d['sym']] if o['type']==want and abs(o['vol']-d['vol'])<1e-9]
        pick=None
        m=re.match(r'(sl|tp) ([\d.]+)',d['cmt'])
        if m and len(c)>1:
            k=m.group(1); x=float(m.group(2))
            cc=[o for o in c if o[k] and abs(float(o[k])-x)<1e-6]
            if cc: c=cc; how['by_'+k]+=1
        if len(c)>1 and d['cmt']=='':
            hm=d['time'].hour*60+d['time'].minute
            # IBS closes 14:55-15:10 CT; VB/NO 14:30 CT  (server = CT+8, or +7 in the US/EU DST gap)
            ib=[o for o in c if o['strat']=='IB']; ot=[o for o in c if o['strat']!='IB']
            ctm=(hm-8*60)%1440
            if ib and ot:
                c = ib if (14*60+50<=ctm<=15*60+20 or 13*60+50<=ctm<=14*60+20 and False) else ot
                how['by_time']+=1
        if not c: print('UNMATCHED',d); continue
        if len(set(o['strat'] for o in c))>1: how['ambiguous']+=1
        o=c[0]; openp[d['sym']].remove(o)
        net=d['profit']+d['comm']+o['comm']+d['swap']+o['swap']
        trades.append(dict(open=o['time'],close=d['time'],sym=d['sym'],strat=o['strat'],side='L' if o['type']=='buy' else 'S',
            vol=o['vol'],entry=o['price'],exit=d['price'],risk=o['risk'],gross=d['profit'],cost=d['comm']+o['comm']+d['swap']+o['swap'],
            net=net,exitcmt=d['cmt']))
    t=pd.DataFrame(trades); t['R']=t.net/t.risk
    print(fn,'deals',len(deals),'trades',len(t),how,'still open',sum(len(v) for v in openp.values()))
    return t
if __name__=='__main__':
    for fn,out in [('fixed_risk_of_1000.html','tf.pkl'),('ReportTester-risk_of_0.5.html','tp.pkl')]:
        t=parse(fn); t.to_pickle(out)
        print(t.groupby('strat').agg(n=('R','size'),R=('R','sum'),avgR=('R','mean'),net=('net','sum'),risk=('risk','median'),nanrisk=('risk',lambda x:x.isna().sum())))
        print('net total',t.net.sum())
