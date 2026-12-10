"""SPEC v8 calibration: Vantage XAUUSD+ M1 bid bars + median spread per minute, from the real ticks, UTC index."""
import sys, numpy as np, pandas as pd; sys.path.insert(0, '../lh_own_set'); import lh_tick as L
out = []
for ym in [str(p) for p in pd.period_range('2024-06', '2026-12', freq='M')]:
    t, b, a = L.vantage_ticks(ym, L.ny7_shift)
    if not len(t): continue
    m = t // 60000; s = np.r_[0, np.flatnonzero(np.diff(m)) + 1]; e = np.r_[s[1:], len(t)]
    sp = pd.Series(a - b).groupby(np.repeat(np.arange(len(s)), e - s)).median().values
    out.append(pd.DataFrame({'open': b[s], 'high': np.maximum.reduceat(b, s), 'low': np.minimum.reduceat(b, s), 'close': b[e - 1], 'spr': sp},
                            index=pd.to_datetime(m[s] * 60000, unit='ms')))
d = pd.concat(out).sort_index(); d = d[~d.index.duplicated()]; d.to_pickle('D:/duka_cache/VT_M1_bidask.pkl')
print(len(d), d.index[0], d.index[-1], 'median spread pts', round(d.spr.median() / 0.01, 1))
