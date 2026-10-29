import numpy as np, pandas as pd
rng=np.random.default_rng(2)
def maxdd(x): eq=np.cumsum(x); return (np.maximum.accumulate(np.r_[0,eq])[1:]-eq).max()
def st(r):
    r=np.asarray(r); bs=rng.choice(r,(5000,len(r))).mean(1)
    return dict(n=len(r),R=r.sum(),avg=r.mean(),pf=r[r>0].sum()/-r[r<0].sum(),win=(r>0).mean(),p=max((bs<=0).mean(),2e-4),dd=maxdd(r),
                mc95=np.percentile([maxdd(rng.permutation(r)) for _ in range(2000)],95))
b=pd.read_pickle('both.pkl').sort_values('open').reset_index(drop=True)
b['yr']=b.close.dt.year; b['stop']=b.risk/(b.gross.abs()/(b.exit-b.entry).abs()).replace(np.inf,np.nan)
for lab,x in [('LONG',b[b.side=='L']),('SHORT',b[b.side=='S']),('BOTH',b)]:
    d=st(x.R); h=len(x)//2
    print(f"\n{lab}: n {d['n']}  {d['R']:.1f}R  avg {d['avg']:.3f}  PF {d['pf']:.2f}  win {d['win']:.0%}  p {d['p']:.4f}  DD {d['dd']:.1f}R  MC95 DD {d['mc95']:.1f}R")
    print('   halves', round(x.R.iloc[:h].sum(),1), round(x.R.iloc[h:].sum(),1), '| years', x.groupby('yr').R.sum().round(1).to_dict())
    r=x.R.sort_values(ascending=False)
    print('   without top 5/10/20:', [round(r.iloc[k:].sum(),1) for k in (5,10,20)], ' top 20 share', f"{r.iloc[:20].sum()/x.R.sum():.0%}")
    for sl in [1,3,5,10]:
        print(f'   +{sl} pt slippage per side: {(x.R-2*sl/x.stop).sum():.1f}R', end='')
    print()
    # exits
    ex=np.where(x.R<=-0.9,'full stop',np.where(x.R.abs()<0.1,'~breakeven','trail/other'))
    print('   exits:',pd.Series(ex).value_counts().to_dict(), ' median hold h', ((x.close-x.open).dt.total_seconds()/3600).median().round(1))
    m=x.groupby(x.close.dt.to_period('M')).R.sum(); roll=m.rolling(12).sum().dropna(); print('   rolling-12m <0 share', round((roll<0).mean(),2), 'min', round(roll.min(),1))
    y=x[x.yr==2026]; pre=x[x.yr<2026].R.values; sims=np.array([rng.choice(pre,len(y)).sum() for _ in range(10000)])
    print(f'   2026: {len(y)} trades {y.R.sum():.1f}R, expected {pre.mean()*len(y):.1f}R, P(worse)={(sims<=y.R.sum()).mean():.2f}')
b.to_pickle('both2.pkl')
