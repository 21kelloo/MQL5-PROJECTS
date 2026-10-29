"""Goat Funded Trader 2-Step Standard, 10k account bought every month for $40, 19 Oct 2026 -> 31 Dec 2027.
Rules (help.goatfundedtrader.com, 2-Step Standard):
  P1 10%, P2 5%, 3 profitable days (>=0.5% of initial, net) per phase; daily DD 5% (reset 5pm NY = server midnight);
  max loss 10% static; funded: payout every 14 days, needs 4 profitable days per cycle (bought after 25 Jul 2026),
  split 80%, first two payouts capped at 6% of initial; Goat Guard (funded only): combined floating loss of open
  positions >= 2% of initial -> 1st trigger split 50%, 2nd trigger breach.
Gold lot sizing: 0.01 lot = 1 oz; lots floored to 0.01 but never below 0.01 (EA NormLot). Gold stops rescaled
to the 2026 regime (per-strategy median 2026 stop / median all-years stop)."""
import numpy as np, pandas as pd, json, sys
base=pd.read_pickle('/home/claude/bt5/t.pkl').sort_values('open').reset_index(drop=True)
INIT=10000.0; FEE=40.0; GAP=21; SPLIT=0.80; GG=0.02*INIT
PLAN_DAYS=int(np.busday_count('2026-10-19','2028-01-01'))
SL={'USTEC':1.0,'XAUUSD':0.10}
g=base.sym=='XAUUSD'
stop=1500/base.vpp.abs()
# per strategy and year: rescale each year's stops so its median matches 2026's median
med=stop[g].groupby([base.strat[g],base.yr[g]]).median()
fac={k:med[(k[0],2026)]/v for k,v in med.items()}
facv=np.array([fac.get((s_,y_),1.0) for s_,y_ in zip(base.strat,base.yr)])
stop_now=np.where(g, stop*facv, np.nan)
days=pd.bdate_range(base.open.min().normalize(), base.close.max().normalize()); nd=len(days)
dix=lambda ts: np.clip(days.searchsorted(pd.to_datetime(ts).normalize()),0,nd-1)

def build(risk, stress, gg_mode='mid', cap_open=None, cap_trade=None):
    tgt=INIT*risk/100.0
    R=base.R.values.copy()
    if stress: R=R-2*base.vpp.abs().values*base.sym.map(SL).values/1500
    f=np.ones(len(base))
    gm=g.values
    n=np.maximum(1,np.floor(tgt/stop_now[gm]+1e-9)); f[gm]=n*stop_now[gm]/tgt
    Rd=R*f*tgt                                    # dollars per trade on the 10k account
    op=base.open.values; cl=base.close.values
    riskd=f*tgt
    keep=np.ones(len(base),bool)
    if cap_open is not None or cap_trade is not None:
        opn=[]
        for j in range(len(base)):
            opn=[(c,r) for c,r in opn if c>op[j]]
            if cap_trade is not None and riskd[j]>cap_trade*INIT+1e-9: keep[j]=False; continue
            if cap_open is not None and sum(r for c,r in opn)+riskd[j]>cap_open*INIT+1e-9: keep[j]=False; continue
            opn.append((cl[j],riskd[j]))
    Rd=np.where(keep,Rd,0.0)
    od=dix(op); cd=dix(cl)
    real=np.bincount(cd,weights=Rd,minlength=nd)  # realised P&L by close day
    ncl=np.bincount(cd,minlength=nd)
    # conservative intraday low: losers counted at open, winners at close
    evd=np.where(Rd<0,od,cd); evt=np.where(Rd<0,op,cl)
    ordr=np.lexsort((evt,evd)); mn=np.zeros(nd); cur=-1; cs=0.0
    for k in ordr:
        d=evd[k]
        if d!=cur: cur=d; cs=0.0
        cs+=Rd[k]; mn[d]=min(mn[d],cs)
    # Goat Guard candidates: at each loser's close, combined floating loss of positions open then
    gg={}
    los=np.where(Rd<0)[0]
    for j in los:
        tj=cl[j]; openm=(op<tj)&(cl>=tj)&keep; idx=np.where(openm)[0]
        fl=0.0
        for i in idx:
            if Rd[i]>=0: continue
            if i==j: fl+=Rd[i]; continue
            if gg_mode=='high': fl+=Rd[i]
            elif gg_mode=='mid': fl+=Rd[i]*(tj-op[i])/(cl[i]-op[i])
            else:   # low: only losers stopped out within 30 minutes of this one
                if cl[i]-tj<=np.timedelta64(30,'m'): fl+=Rd[i]
        if fl<=-GG: gg.setdefault(cd[j],[]).append(frozenset(idx.tolist()))
    ncl=np.bincount(cd[keep],minlength=nd)
    return real,ncl,mn,gg,f[gm],keep.mean()

def account(b,E,F):
    """simulate one account bought on day b to end of data. returns dict of events."""
    bal=INIT; ph=1; pdays=0; fund=None; last=None; npay=0; split=SPLIT; trig=0; lastset=None; pays=[]
    for i in range(b,nd):
        real,ncl,mn,gg=(F if ph==3 else E)[:4]
        if bal+min(mn[i],0)<bal-0.05*INIT or bal+min(mn[i],0)<0.90*INIT:
            return dict(pays=pays,fund=fund,dead=i,phase=ph,gg1=None if trig==0 else gg1)
        if ph==3 and i in gg:
            for s in gg[i]:
                if s!=lastset:
                    trig+=1; lastset=s
                    if trig==1: split=0.50; gg1=i
                    else: return dict(pays=pays,fund=fund,dead=i,phase=ph,gg1=gg1,ggbreach=True)
        bal+=real[i]
        if real[i]>=0.005*INIT and ncl[i]>0: pdays+=1
        if ph==1 and bal>=1.10*INIT and pdays>=3: ph=2; bal=INIT; pdays=0
        elif ph==2 and bal>=1.05*INIT and pdays>=3: ph=3; bal=INIT; pdays=0; fund=i; last=i
        elif ph==3 and i-last>=10 and pdays>=4 and bal>INIT:
            w=bal-INIT
            if npay<2: w=min(w,0.06*INIT)
            pays.append((i,w*split)); bal-=w; npay+=1; pdays=0; last=i
    return dict(pays=pays,fund=fund,dead=None,phase=ph,gg1=None if trig==0 else gg1)

def plan(accs,s):
    end=s+PLAN_DAYS; buys=range(s,end,GAP)
    pay=0.0; first=None; funded=0; alive_f=0; gg1=0; ggb=0; firstfund=None
    for b in buys:
        a=accs[b]
        for d,x in a['pays']:
            if d<end: pay+=x; first=d if first is None else min(first,d)
        if a['fund'] is not None and a['fund']<end:
            funded+=1; firstfund=a['fund'] if firstfund is None else min(firstfund,a['fund'])
            if a['dead'] is None or a['dead']>=end: alive_f+=1
            if a['gg1'] is not None and a['gg1']<end: gg1+=1
            if a.get('ggbreach') and a['dead']<end: ggb+=1
    fees=FEE*len(buys)
    return dict(net=pay-fees,pay=pay,fees=fees,n=len(buys),funded=funded,alive=alive_f,gg1=gg1,ggb=ggb,
                first=None if first is None else first-s, firstfund=None if firstfund is None else firstfund-s)

def evaluate(E,F,key,extra):
    accs={b:account(b,E,F) for b in range(0,nd)}
    res=pd.DataFrame([plan(accs,s) for s in range(0,nd-PLAN_DAYS)])
    A=[accs[b] for b in range(0,nd-PLAN_DAYS)]
    gfa=[a for a in A if a['fund'] is not None]
    o=dict(net_mean=res.net.mean(),net_med=res.net.median(),p10=res.net.quantile(.1),p25=res.net.quantile(.25),
           p75=res.net.quantile(.75),p90=res.net.quantile(.9),p_loss=(res.net<0).mean(),
           fees=res.fees.mean(),pay=res.pay.mean(),funded=res.funded.mean(),alive=res.alive.mean(),
           gg1=res.gg1.mean(),ggb=res.ggb.mean(),first_pay_med=res['first'].median(),first_fund_med=res.firstfund.median(),
           p_nopay=res['first'].isna().mean(),pass_rate=np.mean([a['fund'] is not None for a in A]),
           gg_hit_by_funded=np.mean([a['gg1'] is not None for a in gfa]),
           funded_blown=np.mean([a['dead'] is not None for a in gfa]),**extra)
    out[key]=o
    print(key,{k:round(float(v),3) for k,v in o.items() if v is not None},flush=True)
out={}
MODE=sys.argv[1] if len(sys.argv)>1 else 'all'
for gg_mode in ['mid','low','high']:
  for stress in [False,True]:
    for risk in [0.5,0.6,0.75,1.0]:
        E=build(risk,stress,gg_mode)
        evaluate(E,E,f"nocap|{gg_mode}|{'cost' if stress else 'bt'}|{risk}",dict(gold_risk_mean=float(np.mean(E[4])),gold_over=float(np.mean(E[4]>1.0001)),gold_over_1pct=float(np.mean(E[4]*risk>1.0001)),gg_days=len(E[3])))
        for cap in [1.8]:
            F=build(risk,stress,gg_mode,cap_open=cap/100,cap_trade=1.0/100)
            evaluate(E,F,f"cap{cap}|{gg_mode}|{'cost' if stress else 'bt'}|{risk}",dict(kept=F[5],gg_days=len(F[3])))
json.dump(out,open('/home/claude/plan/goat.json','w'),default=float,indent=1)
print('PLAN_DAYS',PLAN_DAYS,'purchases',len(range(0,PLAN_DAYS,GAP)))
sn=pd.Series(stop_now[g.values]); print(sn.describe()); print(base[g].assign(sn=stop_now[g.values]).groupby('strat').sn.median())
