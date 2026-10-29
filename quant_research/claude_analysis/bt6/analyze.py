import json, numpy as np, pandas as pd
from scipy import stats
rng=np.random.default_rng(42)
R1=1500.0
t=pd.DataFrame(json.load(open('bt6/trades.json')))
t['open']=pd.to_datetime(t.open,format='%Y.%m.%d %H:%M:%S'); t['close']=pd.to_datetime(t.close,format='%Y.%m.%d %H:%M:%S')
t=t.sort_values('close').reset_index(drop=True)
t['R']=t.net/R1
sgn=np.where(t.side=='long',1,-1)
t['vpp']=np.where((t.exit-t.entry)!=0, t.gross/((t.exit-t.entry)*sgn), np.nan)
t['vpp']=t.groupby('strat').vpp.transform(lambda s:s.fillna(s.median()))
t['day']=t.close.dt.normalize()
t['wd']=t.open.dt.day_name(); t['hr']=t.open.dt.hour; t['mon']=t.open.dt.month
NAMES={'VB':'Vault Break','NO':'Overnight Bias ORB','SD':'Smashday','GS':'GoldSpring'}
groups={'Portfolio':t}
for k in ['VB','NO','SD','GS']: groups[k]=t[t.strat==k]
out={}

def maxdd(eq):
    peak=np.maximum.accumulate(np.concatenate([[0],eq])); dd=peak-np.concatenate([[0],eq]); return dd.max()
def streak(x):
    m=c=0
    for v in x:
        c=c+1 if v<0 else 0; m=max(m,c)
    return m
def pf(x): 
    g=x[x>0].sum(); l=-x[x<0].sum(); return g/l if l>0 else np.inf

# ---------- 1. core stats & significance ----------
core={}
for g,d in groups.items():
    r=d.R.values; n=len(r)
    tstat=r.mean()/(r.std(ddof=1)/np.sqrt(n)); p=1-stats.t.cdf(tstat,n-1)
    # sharpe of daily R
    core[g]=dict(n=n,netR=r.sum(),net=d.net.sum(),win=(r>0).mean(),avgR=r.mean(),avgWinR=r[r>0].mean(),avgLossR=r[r<0].mean(),
                 pf=pf(r),t=tstat,p=p,ddR=maxdd(np.cumsum(r)),maxLossStreak=streak(r),
                 payoff=r[r>0].mean()/-r[r<0].mean(), be_win=1/(1+r[r>0].mean()/-r[r<0].mean()))
out['core']=core

# ---------- 2. outlier dependence ----------
outl={}
for g,d in groups.items():
    r=np.sort(d.R.values)[::-1]; n=len(r); res={}
    for lab,k in [('top5',5),('top10',10),('top1pct',int(round(n*.01))),('top5pct',int(round(n*.05)))]:
        rr=r[k:]; res[lab]=dict(k=k,netR=rr.sum(),pf=pf(rr),avgR=rr.mean())
    outl[g]=res
out['outliers']=outl

# ---------- 3. Monte Carlo: day-level reshuffle (keeps same-day correlation) ----------
daily=t.groupby('day').R.sum()
NMC=10000
def mc_shuffle(vals,n=NMC):
    dds=np.empty(n); streaks=np.empty(n); und=np.empty(n)
    for i in range(n):
        p=rng.permutation(vals); eq=np.cumsum(p)
        pk=np.maximum.accumulate(np.concatenate([[0],eq])); dd=pk-np.concatenate([[0],eq])
        dds[i]=dd.max()
        # longest underwater (days)
        uw=(dd>1e-9); best=cur=0
        for v in uw:
            cur=cur+1 if v else 0; best=best if best>cur else cur
        und[i]=best
    return dds,und
mc={}
for g,d in groups.items():
    dv=d.groupby('day').R.sum().values
    dds,und=mc_shuffle(dv, 5000 if g!='Portfolio' else NMC)
    # trade-level streaks
    rv=d.R.values; st=np.array([streak(rng.permutation(rv)) for _ in range(3000)])
    mc[g]=dict(hist_dd=maxdd(np.cumsum(dv)),dd50=np.percentile(dds,50),dd95=np.percentile(dds,95),dd99=np.percentile(dds,99),
               uw50=np.percentile(und,50),uw95=np.percentile(und,95),streak50=np.percentile(st,50),streak95=np.percentile(st,95),
               hist_streak=streak(rv))
    if g=='Portfolio': np.save('bt6/mc_dd_port.npy',dds)
out['mc']=mc

# ---------- 4. Bootstrap annual returns (all weekdays incl. no-trade days) ----------
alldays=pd.bdate_range(t.day.min(),t.day.max())
ds=daily.reindex(alldays,fill_value=0.0)
boot={}
for g,d in groups.items():
    s=d.groupby('day').R.sum().reindex(alldays,fill_value=0.0).values
    yrs=np.array([rng.choice(s,252,replace=True).sum() for _ in range(10000)])
    boot[g]=dict(p5=np.percentile(yrs,5),p50=np.percentile(yrs,50),p95=np.percentile(yrs,95),p_loss_year=(yrs<0).mean(),hist_per_year=s.sum()/(len(s)/252))
out['bootstrap_year']=boot

# ---------- 5. random trade skipping ----------
skip={}
for g,d in groups.items():
    rv=d.R.values; res={}
    for f in [0.1,0.2,0.3]:
        nets=[]; dds=[]
        for _ in range(3000):
            m=rng.random(len(rv))>f; x=rv[m]; nets.append(x.sum()); dds.append(maxdd(np.cumsum(x)))
        nets=np.array(nets); res[f]=dict(net50=np.median(nets),net5=np.percentile(nets,5),p_neg=(nets<0).mean(),dd95=np.percentile(dds,95))
    skip[g]=res
out['skip']=skip

# ---------- 6. cost stress (extra slippage in points, per side) ----------
# extra cost per trade in R = 2 * slip_points * $/pt / 1500
cost={}
for g,d in groups.items():
    res={}
    perpt=(2*d.vpp.abs()/R1).values  # R per 1 point of slippage on entry+exit
    for s in [0,1,2,5,10,20,50]:
        rr=d.R.values-perpt*s*(1 if True else 0)
        res[s]=dict(netR=rr.sum(),pf=pf(rr),avgR=rr.mean())
    # breakeven extra cost as R per trade and as points
    be_R=d.R.mean(); be_pts=d.R.sum()/perpt.sum()
    res['be_R_per_trade']=be_R; res['be_points_per_side']=be_pts
    cost[g]=res
out['cost']=cost
# symbol-specific in points (gold points = $1 price units; USTEC index points)
symcost={}
for sym in ['USTEC','XAUUSD']:
    d=t[t.sym==sym]; perpt=(2*d.vpp.abs()/R1).values
    symcost[sym]=dict(be_points_per_side=d.R.sum()/perpt.sum(), med_R_per_point=np.median(perpt)/2)
out['symcost']=symcost
# R-based haircut
hair={}
for g,d in groups.items():
    r=d.R.values; res={}
    for h in [0.05,0.1,0.2]:
        rr=np.where(r>0,r*(1-h),r*(1+h)); res[h]=dict(netR=rr.sum(),pf=pf(rr))
    for c in [0.02,0.05,0.1]:
        rr=r-c; res['fix'+str(c)]=dict(netR=rr.sum(),pf=pf(rr))
    hair[g]=res
out['haircut']=hair

# ---------- 7. stability ----------
t['yr']=t.close.dt.year; t['q']=t.close.dt.to_period('Q').astype(str); t['ym']=t.close.dt.to_period('M').astype(str)
out['by_year']=t.pivot_table(index='yr',columns='strat',values='R',aggfunc='sum').assign(Portfolio=t.groupby('yr').R.sum()).round(2).to_dict()
out['by_year_pf']={g:{int(y):pf(x.values) for y,x in d.groupby(d.close.dt.year).R} for g,d in groups.items()}
mret=t.groupby('ym').R.sum()
out['months']=dict(n=len(mret),pos=(mret>0).mean(),worst=mret.min(),best=mret.max(),worst_month=mret.idxmin())
qret=t.groupby('q').R.sum(); out['quarters']=dict(n=len(qret),pos=(qret>0).mean(),worst=qret.min(),worst_q=qret.idxmin())
# per strat quarterly % positive
out['strat_q_pos']={g:(d.groupby(d.close.dt.to_period('Q')).R.sum()>0).mean() for g,d in groups.items()}
# rolling 200-trade expectancy for portfolio and per strat (100)
roll={}
for g,d in groups.items():
    w=200 if g=='Portfolio' else 100
    rr=d.R.rolling(w).mean(); roll[g]=dict(min=rr.min(),last=rr.iloc[-1],pct_neg=(rr.dropna()<0).mean(),w=w)
out['rolling']=roll
# first half vs second half; last 12 months
cut=pd.Timestamp('2025-10-15')
halves={}
for g,d in groups.items():
    mid=d.close.iloc[len(d)//2]
    a=d[d.close<mid].R; b=d[d.close>=mid].R; l12=d[d.close>=cut].R
    halves[g]=dict(first_avgR=a.mean(),second_avgR=b.mean(),last12_avgR=l12.mean(),last12_n=len(l12),last12_R=l12.sum(),
                   first_pf=pf(a.values),second_pf=pf(b.values))
out['halves']=halves
# conditions
cond={}
for g,d in groups.items():
    cond[g]=dict(side={k:dict(n=len(x),avgR=x.R.mean(),pf=pf(x.R.values)) for k,x in d.groupby('side')},
                 weekday={k:dict(n=len(x),avgR=x.R.mean(),pf=pf(x.R.values)) for k,x in d.groupby('wd')},
                 month={int(k):dict(n=len(x),avgR=x.R.mean()) for k,x in d.groupby('mon')})
out['conditions']=cond
# tail losses > 1.1R
tail=t[t.R<-1.1]; out['tail']=dict(n=len(tail),by=tail.strat.value_counts().to_dict(),worst=tail.R.min(),sumR=tail.R.sum(),extraR=(tail.R+1).sum())
# exit types
t['ex']=t.exitcmt.str.split(' ').str[0].replace('','time/other')
out['exits']={g:{k:dict(n=len(x),avgR=x.R.mean()) for k,x in d.groupby(d.exitcmt.str.split(' ').str[0].replace('','time/other'))} for g,d in groups.items()}
# ---------- 8. correlation between sub-strategies ----------
dp=t.pivot_table(index='day',columns='strat',values='R',aggfunc='sum').reindex(alldays).fillna(0)
out['corr']=dp.corr().round(3).to_dict()
mp=t.pivot_table(index='ym',columns='strat',values='R',aggfunc='sum').fillna(0)
out['corr_month']=mp.corr().round(3).to_dict()
# DD alone vs combined
out['dd_alone']={k:maxdd(np.cumsum(dp[k].values)) for k in dp}; out['dd_port']=maxdd(np.cumsum(dp.sum(1).values))
out['sum_dd_alone']=sum(out['dd_alone'].values())
# historical max DD period of portfolio
eq=np.cumsum(ds.values); pk=np.maximum.accumulate(eq); ddv=pk-eq; i=ddv.argmax(); j=eq[:i+1].argmax()
rec=np.where(eq[i:]>=pk[i])[0]
out['dd_period']=dict(start=str(ds.index[j].date()),trough=str(ds.index[i].date()),recovered=str(ds.index[i+rec[0]].date()) if len(rec) else None,ddR=ddv.max(),
                      days=int(i-j), rec_days=int(rec[0]) if len(rec) else None)
# same-day multi-loss
day_losses=t[t.R<0].groupby('day').size()
out['multi_loss_days']=dict(ge2=(day_losses>=2).sum(),ge3=(day_losses>=3).sum(),ge4=(day_losses>=4).sum(),worst_day_R=daily.min(),worst_day=str(daily.idxmin().date()))
# concurrent positions max
ev=pd.concat([pd.DataFrame({'t':t.open,'d':1}),pd.DataFrame({'t':t.close,'d':-1})]).sort_values(['t','d'])
out['max_concurrent']=int(ev.d.cumsum().max())
# ---------- 9. risk of ruin / DD probability by risk per trade (day-shuffle MC, 1 year and full) ----------
dds=np.load('bt6/mc_dd_port.npy')
ror={}
for rp in [0.25,0.5,0.75,1.0,1.5]:
    ror[rp]=dict(dd50=np.percentile(dds,50)*rp,dd95=np.percentile(dds,95)*rp,dd99=np.percentile(dds,99)*rp,
                 p_dd_gt10=(dds*rp>10).mean(),p_dd_gt20=(dds*rp>20).mean(),p_dd_gt30=(dds*rp>30).mean(),annual=boot['Portfolio']['p50']*rp)
out['ror']=ror
# Kelly (trade level, approx)
r=t.R.values; out['kelly']=r.mean()/r.var()
t.to_pickle('bt6/t.pkl'); ds.to_pickle('bt6/ds.pkl'); dp.to_pickle('bt6/dp.pkl')
json.dump(out,open('bt6/results.json','w'),default=lambda o: float(o) if isinstance(o,(np.floating,np.integer)) else str(o),indent=1)
print('done')
