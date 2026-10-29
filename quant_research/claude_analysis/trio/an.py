import numpy as np, pandas as pd, warnings; warnings.filterwarnings('ignore')
rng=np.random.default_rng(5)
t=pd.read_pickle('t.pkl').sort_values('open').reset_index(drop=True)
days=pd.bdate_range('2020-01-01','2026-10-23')
def maxdd(x): eq=np.cumsum(x); return (np.maximum.accumulate(np.r_[0,eq])[1:]-eq).max()
for s,slips in [('AC',[0.2,0.5,1.0]),('DC',[0.1,0.2,0.5]),('RB',[0.5,1.0,2.0])]:
    x=t[t.strat==s]; r=x.R.values; h=len(x)//2
    # daily-level bootstrap p (handles clustered trades)
    d=x.groupby(x.open.dt.normalize()).R.sum(); dd=d.values
    bs=rng.choice(dd,(5000,len(dd))).mean(1); p=max((bs<=0).mean(),2e-4)
    print(f"\n##### {s}: n {len(x)} on {len(d)} days | {r.sum():.1f}R avg {r.mean():.3f} PF {r[r>0].sum()/-r[r<0].sum():.2f} win {(r>0).mean():.0%} | p(daily) {p:.4f} | DD {maxdd(r):.1f}R")
    print('  halves', round(x.R.iloc[:h].sum(),1), round(x.R.iloc[h:].sum(),1), '| years', x.groupby('yr').R.sum().round(1).to_dict())
    print('  sides', x.groupby('side').R.agg(['size','sum','mean']).round(3).to_dict())
    print('  sides by year L', x[x.side=='L'].groupby('yr').R.sum().round(1).to_dict(), ' S', x[x.side=='S'].groupby('yr').R.sum().round(1).to_dict())
    rs=np.sort(r)[::-1]; print('  without top 10/20/50:', [round(rs[k:].sum(),1) for k in (10,20,50)])
    print('  slippage per side (price units) ->', {sl: round((x.R-2*sl/x.stop).sum(),1) for sl in slips}, ' median stop', round(x.stop.median(),3))
    print('  exit types', x.exitcmt.str[:2].replace('',"close").value_counts().to_dict(), ' median hold h', round(((x.close-x.open).dt.total_seconds()/3600).median(),1))
    m=x.groupby(x.close.dt.to_period('M')).R.sum(); roll=m.rolling(12).sum().dropna(); print('  rolling-12m <0 share', round((roll<0).mean(),2), 'min', round(roll.min(),1))
    print('  max trades same day', x.groupby(x.open.dt.normalize()).size().max(), ' max open at once', end=' ')
    ev=sorted([(o,1) for o in x.open]+[(c,-1) for c in x.close]); cur=mx=0
    for _,i in ev: cur+=i; mx=max(mx,cur)
    print(mx)
