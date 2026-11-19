import pandas as pd, numpy as np, os
O = '/home/claude/fxresearch/diag/'; os.makedirs(O + 'A', exist_ok=True); os.makedirs(O + 'B', exist_ok=True)
d = pd.read_pickle('/home/claude/fxresearch/duka/XAUUSD_M1L_bidask.pkl').loc['2019-07-01':'2026-10-31']
d.to_pickle(O + 'A/XAUUSD_M1L_bidask.pkl')
s = (d.open_ask - d.open).clip(lower=0.01); h = s / 2; b = d.copy()
for c in ('open', 'high', 'low', 'close'):
    m = (d[c] + d[c + '_ask']) / 2; b[c] = m - h; b[c + '_ask'] = m + h
b.to_pickle(O + 'B/XAUUSD_M1L_bidask.pkl'); print(len(d), 'median spread', round(s.median(), 3))
