import numpy as np, pandas as pd, json
src=open('/home/claude/bt5/ftmo_lib.py').read().replace("t=pd.read_pickle('bt5/t.pkl')","t=None")
exec(src)
base=pd.read_pickle('/home/claude/bt5/t.pkl')
SL={'USTEC':1.0,'XAUUSD':0.10}
SPLIT=0.80; PAYEVERY=10
PLAN_DAYS=int(np.busday_count('2026-10-19','2028-01-01'))   # Mon 19 Oct 2026 -> 31 Dec 2027
GAP=10
def daily(stress):
    global t
    tt=base.copy()
    if stress: tt['R']=tt.R-2*tt.vpp.abs()*tt.sym.map(SL)/1500
    t=tt; D=day_table(True); return D.net.values, D.mn.values, D.op.values
def account(net,mn,op,s,end,risk,initb,fee):
    sc=initb*risk/100.0; phase=1; bal=initb; tdays=0; cash=-fee; paid=0.0; fstart=None; fail_day=None
    for i in range(s,end):
        low=bal+mn[i]*sc; nb=bal+net[i]*sc
        if low<bal-0.05*initb or low<0.90*initb: return cash,phase,i
        bal=nb; tdays+=op[i]
        if phase==1 and bal>=1.10*initb and tdays>=4: phase=2; bal=initb; tdays=0
        elif phase==2 and bal>=1.05*initb and tdays>=4: phase=3; bal=initb; fstart=i
        elif phase==3 and (i-fstart)>0 and (i-fstart)%PAYEVERY==0 and bal>initb:
            p=(bal-initb)*SPLIT; cash+=p; bal=initb
    return cash,phase,None
out={}
for fee50 in [300.0]:
  for stress in [False,True]:
    net,mn,op=daily(stress); nd=len(net); lab='extra costs' if stress else 'backtest'
    out[lab]={}
    n_buy=len(range(0,PLAN_DAYS,GAP))
    plans={'1: 5k every 2 weeks, 2% risk':('multi',2.0),'2: 5k every 2 weeks, 1% risk':('multi',1.0),
           '3: one 50k, 0.5% risk':('single',0.5),'3b: 50k at 0.5%, rebuy if it fails':('rebuy',0.5),
           'Ref: 5k every 2 weeks, 0.75% risk':('multi',0.75)}
    for name,(kind,risk) in plans.items():
        tots=[];funded=[];bought=[]
        for s in range(0,nd-PLAN_DAYS):
            end=s+PLAN_DAYS
            if kind=='multi':
                rs=[account(net,mn,op,s+k*GAP,end,risk,5000,17.0) for k in range(n_buy)]
                tots.append(sum(r[0] for r in rs)); funded.append(sum(1 for r in rs if r[1]==3 and r[2] is None)); bought.append(n_buy)
            elif kind=='single':
                r=account(net,mn,op,s,end,risk,50000,fee50); tots.append(r[0]); funded.append(1 if (r[1]==3 and r[2] is None) else 0); bought.append(1)
            else:
                cash=0.0; i=s; nb=0; alive=0
                while i<end:
                    r=account(net,mn,op,i,end,risk,50000,fee50); cash+=r[0]; nb+=1
                    if r[2] is None: alive=1 if r[1]==3 else 0; break
                    i=r[2]+1
                tots.append(cash); funded.append(alive); bought.append(nb)
        tots=np.array(tots)
        out[lab][name]=dict(spent=float(np.mean(bought))*(17 if kind=='multi' else fee50),accounts=float(np.mean(bought)),mean=tots.mean(),median=np.median(tots),p10=np.percentile(tots,10),p90=np.percentile(tots,90),
                            p_loss=(tots<0).mean(),worst=tots.min(),best=tots.max(),funded_end=float(np.mean(funded)))
        print(lab,name,{k:round(v,2) for k,v in out[lab][name].items()})
print('plan length (trading days):',PLAN_DAYS,'purchases:',len(range(0,PLAN_DAYS,GAP)))
json.dump(out,open('/home/claude/plan/res2.json','w'),default=float,indent=1)
