import pandas as pd
D='/home/claude/fxresearch/duka/'; O='/tmp/claude-0/-home-claude/23cfed6d-abb7-5b37-a534-9b5b5a3065a0/scratchpad/duka_nov/'
for sym,src,start in (('XAUUSD','M1L','2025-06-01'),('GER40','M1L','2013-01-01')):
    a=pd.read_pickle(f'{D}{sym}_{src}_bidask.pkl').loc[start:]; b=pd.read_pickle(f'{D}{sym}_M1_bidask_from2026-11-01.pkl')
    c=pd.concat([a,b]); c=c[~c.index.duplicated()].sort_index()
    c.to_pickle(f'{O}{sym}_{"M1" if sym=="XAUUSD" else "M1L"}_bidask.pkl'); print(sym,c.index[0],c.index[-1],len(c))
