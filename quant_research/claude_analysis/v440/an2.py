import numpy as np, pandas as pd, warnings; warnings.filterwarnings('ignore')
rng=np.random.default_rng(12)
t=pd.read_pickle('t.pkl'); dm=pd.read_pickle('dm.pkl'); S=list(dm.columns)
W=dict(VB=1,NO=1.5,SD=.5,GS=1,IB=1.5,RJ=1,NM=.5,RB=1,DC=1,AC=.5); w=pd.Series(W)
def maxdd(x): eq=np.cumsum(x); return (np.maximum.accumulate(np.r_[0,eq])[1:]-eq).max()
sh=lambda a: a.mean()/a.std()*np.sqrt(252)
P=(dm*w).sum(axis=1)
# downside contribution
neg=P<0
print('Share of losses on losing portfolio days:', ((dm[neg]*w).sum()/P[neg].sum()).round(3).to_dict())
dd=P['2020-11-11':'2021-03-29']; print('Worst drawdown (2020-11 -> 2021-03) by strategy (R):', (dm.loc[dd.index]*w).sum().round(1).to_dict(), 'total', round(dd.sum(),1))
# slippage stress
t['vpp']=(t.gross.abs()/(t.exit-t.entry).abs()).replace(np.inf,np.nan)
t['vpp']=t.vpp.fillna(t.groupby('strat').vpp.transform('median'))
t['stop']=t.risk/t.vpp
SL={'USTEC':1.0,'US500':0.25,'XAUUSD':0.10,'USDJPY':0.005,'DE40':1.0}
t['wt']=t.strat.map(W)
for mult,lab in [(0,'as tested'),(1,'normal extra slippage'),(2,'double'),(3,'triple')]:
    R=(t.R-2*mult*t.sym.map(SL)/t.stop)*t.wt
    by=R.groupby(t.strat).sum()
    print(f'{lab:22}: portfolio {R.sum():6.0f}R | per strategy', by.round(0).astype(int).to_dict())
print('extra cost per trade in R at normal slippage:', (2*t.sym.map(SL)/t.stop).groupby(t.strat).mean().round(3).to_dict())
# top-trade dependence
R=(t.R*t.wt).sort_values(ascending=False)
print('portfolio without top 1% / 2% / 5% of trades:', [round(R.iloc[int(len(R)*q):].sum(),0) for q in (0.01,0.02,0.05)], 'of', round(R.sum(),0))
# open risk concurrency (weighted R) and gold stacking
ev=[]
for o,c,s,sym in zip(t.open,t.close,t.strat,t.sym): ev+= [(o,1,W[s],sym),(c,-1,W[s],sym)]
ev.sort(key=lambda x:(x[0],x[1]))
cur=0; gold=0; mx=0; gmx=0; at=[]
for tm,i,ww,sym in ev:
    cur+=i*ww; mx=max(mx,cur)
    if sym=='XAUUSD': gold+=i*ww; gmx=max(gmx,gold)
    if i==1: at.append(cur)
at=np.array(at); print(f'open risk (weighted R): median at entry {np.median(at):.1f}, 95th {np.percentile(at,95):.1f}, 99th {np.percentile(at,99):.1f}, max {mx:.1f}; gold max {gmx:.1f}')
# regime: gold strategies in years when gold fell / flat vs rose (gold yearly return approx from AC/DC? use known: 2020 +25, 2021 -4, 2022 0, 2023 +13, 2024 +27, 2025 +60, 2026 up)
y=(dm*w).groupby(dm.index.year).sum()
print('weighted R by year and strategy:'); print(y.round(1).to_string())
