import numpy as np, pandas as pd, json
src=open('/home/claude/bt5/ftmo_lib.py').read().replace("t=pd.read_pickle('bt5/t.pkl')","t=None")
exec(src)
base=pd.read_pickle('/home/claude/bt5/t.pkl')
SL={'USTEC':1.0,'XAUUSD':0.10}
FEE=60.0; SPLIT=0.80; INITB=5000.0
H=252          # each account runs at most 12 months after purchase
PAYEVERY=10    # funded payout every 2 weeks (10 trading days)
def daily(stress):
    global t
    tt=base.copy()
    if stress: tt['R']=tt.R-2*tt.vpp.abs()*tt.sym.map(SL)/1500
    t=tt; D=day_table(True); return D.net.values, D.mn.values, D.op.values
def account(net,mn,op,s,risk):
    """one 5k 2-step account bought on day s. returns (cash, passed, funded_days, payouts)"""
    sc=INITB*risk/100.0; nd=len(net); end=min(nd,s+H)
    phase=1; bal=INITB; tdays=0; i=s; cash=-FEE; paid=0.0; refunded=False; fstart=None
    while i<end:
        low=bal+mn[i]*sc; nb=bal+net[i]*sc
        if low<bal-0.05*INITB or low<0.90*INITB: return cash,phase>=3,(i-fstart if fstart else 0),paid   # breach
        bal=nb; tdays+=op[i]
        if phase==1 and bal>=1.10*INITB and tdays>=4: phase=2; bal=INITB; tdays=0
        elif phase==2 and bal>=1.05*INITB and tdays>=4: phase=3; bal=INITB; fstart=i
        elif phase==3 and (i-fstart)>0 and (i-fstart)%PAYEVERY==0 and bal>INITB:
            p=(bal-INITB)*SPLIT; cash+=p; paid+=p; bal=INITB
            if not refunded: cash+=FEE; refunded=True
        i+=1
    return cash,phase>=3,(i-fstart if fstart else 0),paid
res={}
for stress in [False,True]:
    net,mn,op=daily(stress); nd=len(net)
    lab='extra costs' if stress else 'backtest'
    res[lab]={}
    # single-account stats over every possible start (need full horizon)
    starts=np.arange(0,nd-H)
    for risk in [0.5,0.75,1.0,2.0]:
        r=np.array([account(net,mn,op,s,risk) for s in starts],dtype=float)
        cash,passed=r[:,0],r[:,1]
        res[lab][risk]=dict(ev=cash.mean(),median=np.median(cash),p_pass=passed.mean(),p_profit=(cash>0).mean(),p5=np.percentile(cash,5),p95=np.percentile(cash,95),avg_payout=r[:,3].mean())
        print(lab,risk,{k:round(v,3) for k,v in res[lab][risk].items()})
    # plans: start a plan on every historical day where it fits
    plans={'A: 2% risk, 1 account every 2 weeks (26 in a year)':(2.0,26,10),
           'B: 1% risk, 1 account every 2 weeks (26 in a year)':(1.0,26,10),
           'C: 0.5% risk, 50 accounts on day one':(0.5,50,0),
           'Ref: 0.75% risk, 1 account every 2 weeks':(0.75,26,10)}
    res[lab]['plans']={}
    cache={}
    for name,(risk,n,gap) in plans.items():
        tot=[]
        last=nd-H-gap*(n-1)
        for s in range(0,last):
            v=0.0
            for k in range(n):
                key=(risk,s+k*gap)
                if key not in cache: cache[key]=account(net,mn,op,s+k*gap,risk)[0]
                v+=cache[key]
            tot.append(v)
        tot=np.array(tot)
        res[lab]['plans'][name]=dict(fees=n*FEE,mean=tot.mean(),median=np.median(tot),p5=np.percentile(tot,5),p95=np.percentile(tot,95),p_loss=(tot<0).mean(),worst=tot.min(),roi=tot.mean()/(n*FEE))
        print(lab,name,{k:round(v,2) for k,v in res[lab]['plans'][name].items()})
json.dump(res,open('/home/claude/plan/res.json','w'),default=float,indent=1)
