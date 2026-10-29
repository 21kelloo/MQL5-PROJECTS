import numpy as np, pandas as pd
rng=np.random.default_rng(3)
exec(open('/home/claude/bt5/ftmo_lib.py').read().replace("t=pd.read_pickle('bt5/t.pkl')","t=None"))
base=pd.read_pickle('/home/claude/bt5/t.pkl')
def pf(x): return x[x>0].sum()/-x[x<0].sum()
def maxdd(r): e=np.concatenate([[0],np.cumsum(r)]); return (np.maximum.accumulate(e)-e).max()
for lab,tt in [('Gold only (SD+GS)',base[base.sym=='XAUUSD']),('Index only (VB+NO)',base[base.sym=='USTEC']),('Full portfolio',base)]:
    daily=tt.groupby(tt.close.dt.normalize()).R.sum()
    m=tt.groupby(tt.close.dt.to_period('M')).R.sum(); y=tt.groupby(tt.close.dt.year).R.sum()
    globals()['t']=tt; D=day_table(True); nd=len(D); N=20000;S=750
    s1,u1=run(rng.integers(0,nd,(N,S)),D,1.0,'2step',0.10); s2,u2=run(rng.integers(0,nd,(N,S)),D,1.0,'2step',0.05); both=(s1==1)&(s2==1)
    print(f"{lab}: n {len(tt)} netR {tt.R.sum():.0f} R/yr {tt.R.sum()/6.79:.1f} PF {pf(tt.R):.2f} maxDD {maxdd(daily.values):.1f}R  return/DD {tt.R.sum()/6.79/maxdd(daily.values):.2f}  "
          f"losing months {(m<0).mean():.0%} worst month {m.min():.1f}R  losing years {(y<0).sum()}  worst day {daily.min():.1f}R  "
          f"FTMO 2-step @1%: pass {both.mean():.0%}, median days {np.median((u1+u2)[both]):.0f}")
