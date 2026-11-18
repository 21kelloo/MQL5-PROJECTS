import sys, pandas as pd
sys.path.insert(0,'/home/claude/mql5-projects/research/sapsan_bidask/code'); import ba_sims as B
B.DUKA='/tmp/claude-0/-home-claude/23cfed6d-abb7-5b37-a534-9b5b5a3065a0/scratchpad/duka_nov/'
d=B.load('XAUUSD','M1'); print(d.index[0],d.index[-1])
r=B.run('SD',d,'XAUUSD'); r.to_csv(B.DUKA+'../lastmonth/sd_trades.csv',index=False); print(len(r))
