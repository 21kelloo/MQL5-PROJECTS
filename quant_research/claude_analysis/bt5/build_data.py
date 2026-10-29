import json, numpy as np, pandas as pd
o=json.load(open('bt5/results.json')); f=json.load(open('bt5/ftmo.json')); f2=json.load(open('bt5/ftmo2.json'))
t=pd.read_pickle('bt5/t.pkl'); dp=pd.read_pickle('bt5/dp.pkl')
D='bt5/dash/'
def pf(x):
    g=x[x>0].sum(); l=-x[x<0].sum(); return g/l if l>0 else None
def w(name,rows): json.dump(rows,open(D+name,'w'),default=float,indent=0)
NAMES={'VB':'Vault Break','NO':'Overnight Bias ORB','SD':'Smashday','GS':'GoldSpring','Portfolio':'Portfolio'}
SYM={'VB':'USTEC','NO':'USTEC','SD':'XAUUSD','GS':'XAUUSD','Portfolio':'Both'}
c=o['core']; mc=o['mc']; b=o['bootstrap_year']; h=o['halves']; cost=o['cost']
# KPI
kpi=[dict(trades=c['Portfolio']['n'],net_usd=c['Portfolio']['net'],net_R=c['Portfolio']['netR'],pf=c['Portfolio']['pf'],avgR=c['Portfolio']['avgR'],
          win=c['Portfolio']['win'],t_stat=c['Portfolio']['t'],hist_dd_R=mc['Portfolio']['hist_dd'],mt5_dd_pct=0.2602,mc95_dd_R=mc['Portfolio']['dd95'],
          mc99_dd_R=mc['Portfolio']['dd99'],be_slip_ustec=o['symcost']['USTEC']['be_points_per_side'],be_slip_gold=o['symcost']['XAUUSD']['be_points_per_side'],
          ftmo2_075=f['conservative']['0.75']['boot']['two_step'],ftmo2_075_hist=f['conservative']['0.75']['hist']['two_step'],
          ftmo2_075_days=f['conservative']['0.75']['boot']['two_step_days_med'],p_loss_year=b['Portfolio']['p_loss_year'],
          dd_start=o['dd_period']['start'],dd_recovered=o['dd_period']['recovered'],risk_usd=1500)]
w('kpi.json',kpi)
# strategies
rows=[]
for g in ['Portfolio','NO','VB','SD','GS']:
    rows.append(dict(strategy=NAMES[g],symbol=SYM[g],trades=c[g]['n'],net_R=c[g]['netR'],win=c[g]['win'],avgR=c[g]['avgR'],pf=c[g]['pf'],
                     t_stat=c[g]['t'],p_value=c[g]['p'],hist_dd_R=mc[g]['hist_dd'],mc95_dd_R=mc[g]['dd95'],p_loss_year=b[g]['p_loss_year'],
                     be_slip=cost[g]['be_points_per_side'] if g!='Portfolio' else None,
                     first_half_avgR=h[g]['first_avgR'],second_half_avgR=h[g]['second_avgR'],last12_avgR=h[g]['last12_avgR'],
                     max_loss_streak=c[g]['maxLossStreak'],q_pos=o['strat_q_pos'][g]))
w('strategies.json',rows)
# equity monthly cumulative R
t['ym']=t.close.dt.to_period('M')
m=t.pivot_table(index='ym',columns='strat',values='R',aggfunc='sum').fillna(0)
m['Portfolio']=m.sum(axis=1); m=m.cumsum()
eq=[]
for ym,r in m.iterrows():
    for g in ['Portfolio','NO','VB','SD','GS']: eq.append(dict(month=str(ym),strategy=NAMES[g],cum_R=round(r[g],3)))
w('equity.json',eq)
# yearly
y=t.pivot_table(index=t.close.dt.year,columns='strat',values='R',aggfunc='sum'); y['Portfolio']=y.sum(axis=1)
yr=[]
for yy,r in y.iterrows():
    for g in ['Portfolio','NO','VB','SD','GS']:
        x=t[(t.close.dt.year==yy)&((t.strat==g)|(g=='Portfolio'))].R.values
        yr.append(dict(year=int(yy),strategy=NAMES[g],net_R=round(r[g],2),pf=pf(x),trades=len(x)))
w('yearly.json',yr)
# MC histogram
dds=np.load('bt5/mc_dd_port.npy'); cnt,edges=np.histogram(dds,bins=40)
w('mc_dd.json',[dict(dd_lo=edges[i],dd_hi=edges[i+1],runs=int(cnt[i])) for i in range(len(cnt))])
w('mc_summary.json',[dict(strategy=NAMES[g],hist_dd_R=mc[g]['hist_dd'],dd50_R=mc[g]['dd50'],dd95_R=mc[g]['dd95'],dd99_R=mc[g]['dd99'],
                         streak95=mc[g]['streak95'],uw95_days=mc[g]['uw95'],skip30_net5=o['skip'][g]['0.3']['net5'],skip30_pneg=o['skip'][g]['0.3']['p_neg'],
                         yr_p5=b[g]['p5'],yr_p50=b[g]['p50'],yr_p95=b[g]['p95']) for g in ['Portfolio','NO','VB','SD','GS']])
# cost scenarios: USTEC points / gold $ per side
scen=[(0,0),(0.5,0.05),(1,0.1),(2,0.2),(3,0.3),(4,0.4),(5,0.5)]
cr=[]
for i,(u,gd) in enumerate(scen):
    slip=np.where(t.sym=='USTEC',u,gd); R2=t.R-2*t.vpp.abs()*slip/1500
    for g in ['Portfolio','NO','VB','SD','GS']:
        mk=np.ones(len(t),bool) if g=='Portfolio' else (t.strat==g).values
        x=R2[mk].values
        cr.append(dict(level=i,ustec_pts=u,gold_usd=gd,strategy=NAMES[g],pf=pf(x),avgR=x.mean(),net_R=x.sum()))
w('cost.json',cr)
# outliers
ol=[]
for g in ['Portfolio','NO','VB','SD','GS']:
    ol.append(dict(strategy=NAMES[g],scenario='All trades',removed=0,net_R=c[g]['netR'],pf=c[g]['pf']))
    for lab,name in [('top5','Best 5 removed'),('top10','Best 10 removed'),('top1pct','Best 1% removed'),('top5pct','Best 5% removed')]:
        v=o['outliers'][g][lab]; ol.append(dict(strategy=NAMES[g],scenario=name,removed=v['k'],net_R=v['netR'],pf=v['pf']))
w('outliers.json',ol)
# correlation
co=[]
order=['NO','VB','SD','GS']
for a in order:
    for bb in order:
        co.append(dict(a=NAMES[a],b=NAMES[bb],daily=o['corr'][a][bb],monthly=o['corr_month'][a][bb]))
w('corr.json',co)
w('dd_diversification.json',[dict(item=NAMES[k]+' alone',dd_R=v) for k,v in o['dd_alone'].items()]+[dict(item='Sum of standalone drawdowns',dd_R=o['sum_dd_alone']),dict(item='Portfolio',dd_R=o['dd_port'])])
# FTMO
fr=[]
for risk in ['0.25','0.5','0.75','1.0','1.25','1.5']:
    bb=f['conservative'][risk]['boot']; hh=f['conservative'][risk]['hist']
    fr.append(dict(risk_pct=float(risk),program='2-Step',method='Monte Carlo',pass_rate=bb['two_step'],phase1=bb['p1_pass'],days_med=bb['two_step_days_med']))
    fr.append(dict(risk_pct=float(risk),program='2-Step',method='Historical starts',pass_rate=hh['two_step'],phase1=hh['p1_pass'],days_med=hh['two_step_days_med']))
    fr.append(dict(risk_pct=float(risk),program='1-Step',method='Monte Carlo',pass_rate=bb['one_step'],phase1=None,days_med=bb['one_step_days_med']))
    fr.append(dict(risk_pct=float(risk),program='1-Step',method='Historical starts',pass_rate=hh['one_step'],phase1=None,days_med=hh['one_step_days_med']))
w('ftmo.json',fr)
fv=[]; VN={'full':'As backtested','exGS':'Without GoldSpring','full_stress':'Extra costs','exGS_stress':'Without GoldSpring + extra costs'}
for k,v in f2.items():
    for risk,r in v.items():
        fv.append(dict(variant=VN[k],risk_pct=float(risk),two_step_mc=r['two_step'],two_step_hist=r['hist_two'],one_step_mc=r['one_step'],one_step_hist=r['hist_one'],days_med=r['days2']))
w('ftmo_variants.json',fv)
# risk sizing
w('risk.json',[dict(risk_pct=float(k),dd50_pct=v['dd50'],dd95_pct=v['dd95'],dd99_pct=v['dd99'],p_dd_gt10=v['p_dd_gt10'],p_dd_gt20=v['p_dd_gt20'],p_dd_gt30=v['p_dd_gt30'],annual_pct=v['annual']) for k,v in o['ror'].items()])
print({k:v for k,v in kpi[0].items()})
import os; print({x:os.path.getsize(D+x) for x in os.listdir(D)})
