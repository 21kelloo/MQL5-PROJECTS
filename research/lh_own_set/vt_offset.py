"""Find MT5(Vantage) tick-time -> UTC offset by matching minute bid closes with Dukascopy M1 (UTC)."""
import numpy as np, pandas as pd
d = pd.read_pickle('D:/duka_cache/XAUUSD_M1.pkl').bid_close
for ym in ['202601', '202603', '202604', '202607', '202611', '202612']:
    z = np.load(f'D:/duka_cache/vantage_ticks/XAUUSD+_{ym}.npz'); t = z['t']; b = z['b'] / 100
    s = pd.Series(b, index=pd.to_datetime(t, unit='ms')).resample('1min').last().dropna()
    res = []
    for h in range(-1, 5):
        v = s.copy(); v.index = v.index - pd.Timedelta(hours=h)
        j = pd.concat([v, d], axis=1, join='inner').dropna()
        res.append((h, len(j), round(float((j.iloc[:, 0] - j.iloc[:, 1]).abs().median()), 3)))
    best = min(res, key=lambda r: r[2]); print(ym, 'best shift', best, '| all', res)
