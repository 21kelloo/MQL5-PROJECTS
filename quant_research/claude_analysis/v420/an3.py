import numpy as np, pandas as pd
rng=np.random.default_rng(3)
t=pd.read_pickle('t.pkl')
for s,slips in [('RJ',[0.002,0.005,0.01,0.02]),('IB',[0.25,0.5,1.0,2.0])]:
    x=t[t.strat==s].copy(); r=x.R.sort_values(ascending=False)
    print(f'\n##### {s}  n={len(x)}  total {x.R.sum():.1f}R')
    for k in [5,10,20,50]: print(f'  without top {k:>2}: {r.iloc[k:].sum():6.1f}R  (top {k} = {r.iloc[:k].sum()/x.R.sum()*100:.0f}% of profit)')
    print('  median stop:', x.stop.median().round(4), ' cost/trade R', (x.cost/x.risk).mean().round(4))
    # extra slippage per side, price units (USDJPY pips=0.01; US500/USTEC points)
    for sl in slips:
        if s=='IB':
            # index points: scale by symbol (USTEC ~ 3.5x US500 price)
            adj=np.where(x.sym=='USTEC',sl*3.5,sl)
        else: adj=sl
        Rs=x.R-2*adj/x.stop
        print(f'  extra slippage {sl} per side -> {Rs.sum():6.1f}R, avg {Rs.mean():.3f}')
    # breakeven
    lo,hi=0,1 if s=='RJ' else 50
    for _ in range(50):
        mid=(lo+hi)/2; adj=np.where(x.sym=='USTEC',mid*3.5,mid) if s=='IB' else mid
        if (x.R-2*adj/x.stop).sum()>0: lo=mid
        else: hi=mid
    print('  breakeven extra slippage per side:',round(lo,4), '(USDJPY price units; 0.01 = 1 pip)' if s=='RJ' else '(US500 points; USTEC 3.5x)')
    print('  by side:', x.groupby('side').R.agg(['size','sum','mean']).round(3).to_dict())
    print('  by weekday:', x.groupby(x.open.dt.dayofweek).R.sum().round(1).to_dict())
    if s=='IB': print('  by symbol:', x.groupby('sym').R.agg(['size','sum','mean']).round(3).to_dict())
    q=x.groupby(x.close.dt.to_period('Q')).R.sum(); print('  quarters negative:',(q<0).sum(),'of',len(q))
    # rolling 12-month
    m=x.groupby(x.close.dt.to_period('M')).R.sum(); roll=m.rolling(12).sum().dropna()
    print('  rolling 12m R: min',roll.min().round(1),'at',roll.idxmin(),' share of 12m windows < 0:',(roll<0).mean().round(2))
    # 2026 so far vs expectation
    y=x[x.close.dt.year==2026]; pre=x[x.close.dt.year<2026].R.values
    sims=np.array([rng.choice(pre,len(y)).sum() for _ in range(20000)])
    print(f'  2026: {len(y)} trades, {y.R.sum():.1f}R; expected {pre.mean()*len(y):.1f}R; P(this bad or worse | edge unchanged) = {(sims<=y.R.sum()).mean():.3f}')
    print('  2026 by month:', y.groupby(y.close.dt.month).R.sum().round(1).to_dict())
x=t[t.strat=='RJ']; top=x.sort_values('R',ascending=False).head(20)
print('\nRJ top 20 trades:'); print(top[['open','side','R','stop']].assign(wd=top.open.dt.day_name().str[:3],dom=top.open.dt.day).to_string())
