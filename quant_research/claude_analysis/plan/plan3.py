import numpy as np, pandas as pd, json
src=open('/home/claude/bt5/ftmo_lib.py').read().replace("t=pd.read_pickle('bt5/t.pkl')","t=None")
exec(src)
base=pd.read_pickle('/home/claude/bt5/t.pkl')
SL={'USTEC':1.0,'XAUUSD':0.10}
SPLIT=0.80; PAYEVERY=10; GAP=10; RISK=1.0
PLAN_DAYS=int(np.busday_count('2026-10-19','2028-01-01'))
plan_dates=pd.bdate_range('2026-10-19',periods=PLAN_DAYS)
def daily(stress):
    global t
    tt=base.copy()
    if stress: tt['R']=tt.R-2*tt.vpp.abs()*tt.sym.map(SL)/1500
    t=tt; D=day_table(True); return D.net.values, D.mn.values, D.op.values
def account(net,mn,op,s,end,initb):
    """payout timeline for one account bought on day s (fee handled outside). returns list of (day,amount), status"""
    sc=initb*RISK/100.0; phase=1; bal=initb; tdays=0; fstart=None; pays=[]
    for i in range(s,end):
        low=bal+mn[i]*sc; nb=bal+net[i]*sc
        if low<bal-0.05*initb or low<0.90*initb: return pays,'failed' if phase<3 else 'blown'
        bal=nb; tdays+=op[i]
        if phase==1 and bal>=1.10*initb and tdays>=4: phase=2; bal=initb; tdays=0
        elif phase==2 and bal>=1.05*initb and tdays>=4: phase=3; bal=initb; fstart=i
        elif phase==3 and (i-fstart)>0 and (i-fstart)%PAYEVERY==0 and bal>initb:
            pays.append((i,(bal-initb)*SPLIT)); bal=initb
    return pays,('funded' if phase==3 else 'in challenge')
def run_plan(net,mn,op,s,switch_at,fee5=17.0,fee25=90.0):
    end=s+PLAN_DAYS; cum=0.0; fees=0.0; payouts=0.0; switch_day=None
    events=[]   # (day, amount) future payouts
    buys=list(range(s,end,GAP)); n5=n25=0; f5=f25=0
    for b in buys:
        # cash in all payouts that happened before this purchase day to decide size
        cum=sum(a for d,a in events if d<b)
        big = switch_at is not None and cum>=switch_at
        if big and switch_day is None:
            switch_day=min(d for d,a in sorted(events) if sum(x for y,x in events if y<=d)>=switch_at)
        size=25000 if big else 5000
        fees+= fee25 if big else fee5
        p,st=account(net,mn,op,b,end,size); events+=p
        if big: n25+=1; f25+= st=='funded'
        else: n5+=1; f5+= st=='funded'
    total_pay=sum(a for d,a in events)
    if switch_at is not None and switch_day is None:
        c=0
        for d,a in sorted(events):
            c+=a
            if c>=switch_at: switch_day=d; break
    first_pay=min((d for d,a in events),default=None)
    return dict(net=total_pay-fees,payouts=total_pay,fees=fees,switch_days=(switch_day-s) if switch_day is not None else None,
                first_pay_days=(first_pay-s) if first_pay is not None else None,n5=n5,n25=n25,funded5=f5,funded25=f25)
out={}
for stress in [False,True]:
    net,mn,op=daily(stress); nd=len(net); lab='extra costs' if stress else 'backtest'
    out[lab]={}
    for name,sw in [('5k only (option 2)',None),('5k, then 25k after $5k payouts',5000.0)]:
        rs=[run_plan(net,mn,op,s,sw) for s in range(0,nd-PLAN_DAYS)]
        df=pd.DataFrame(rs)
        sd=df.switch_days.dropna(); fp=df.first_pay_days.dropna()
        out[lab][name]=dict(net_mean=df.net.mean(),net_median=df.net.median(),net_p10=df.net.quantile(.1),net_p25=df.net.quantile(.25),net_p75=df.net.quantile(.75),net_p90=df.net.quantile(.9),
            p_loss=(df.net<0).mean(),fees_mean=df.fees.mean(),payouts_mean=df.payouts.mean(),
            p_switch=df.switch_days.notna().mean(),switch_median_days=sd.median() if len(sd) else None,switch_p25=sd.quantile(.25) if len(sd) else None,switch_p75=sd.quantile(.75) if len(sd) else None,
            first_pay_median=fp.median(),n25_mean=df.n25.mean(),funded25_mean=df.funded25.mean(),funded5_mean=df.funded5.mean())
        print(lab,name,{k:(round(v,2) if v is not None else None) for k,v in out[lab][name].items()})
def day2date(d): 
    return None if d is None else str(plan_dates[min(int(round(d)),PLAN_DAYS-1)].date())
for lab in out:
    o=out[lab]['5k, then 25k after $5k payouts']
    print(lab,'switch date median',day2date(o['switch_median_days']),'IQR',day2date(o['switch_p25']),'-',day2date(o['switch_p75']),'first payout',day2date(o['first_pay_median']))
json.dump(out,open('/home/claude/plan/res3.json','w'),default=float,indent=1)
