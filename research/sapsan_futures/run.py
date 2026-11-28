"""Run all strategies -> results/trades_all.csv (local) + summaries via analyze.py"""
import os, time, pandas as pd
from sf import *; import strats as S
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'results'); os.makedirs(OUT, exist_ok=True)
t0 = time.time()
N = load_mnq(); print('MNQ', N.n, pd.Timestamp(N.ct[0]), pd.Timestamp(N.ct[-1]), flush=True)
atr = session_atr_table(N); B15 = bars(N, 15); B5 = bars(N, 5); adx = mt5_adx(B15)
print('indicators', round(time.time() - t0), 's', flush=True)
T = []
for name, fn in [('VB', lambda: S.vault_break(N, atr)), ('NO', lambda: S.night_orb(N, atr, B15, adx)),
                 ('RN', lambda: S.range_nas(N)), ('NM', lambda: S.nasmom(N, B5)), ('CE50', lambda: S.ce50(N, B15))]:
    r = fn(); T += r; print(name, len(r), 'trades', round(time.time() - t0), 's', flush=True)
G = load_gold(); print('GOLD', G.n, pd.Timestamp(G.ct[0]), pd.Timestamp(G.ct[-1]), flush=True)
for name, fn in [('RG', lambda: S.gold_range(G)), ('RG1pct', lambda: S.gold_range(G, 1.0))]:
    r = fn(); T += r; print(name, len(r), 'trades', round(time.time() - t0), 's', flush=True)
df = pd.DataFrame(T); df.to_csv(f'{OUT}/trades_all.csv', index=False)
PPT = {'RG': 10.0, 'RG1pct': 10.0}
df['ppt'] = df.strategy.map(PPT).fillna(2.0)
df['R'] = (df.pnl_pts * df.ppt - COMM) / (df.risk_pts * df.ppt)
print(df.groupby('strategy').agg(n=('R', 'size'), win=('R', lambda r: round(100 * (r > 0).mean(), 1)),
      pf=('R', lambda r: round(r[r > 0].sum() / -r[r < 0].sum(), 2)), netR=('R', 'sum'), avgR=('R', 'mean'),
      risk_med=('risk_pts', 'median')).round(3).to_string())
print(df.groupby(['strategy', 'why']).size().unstack(fill_value=0).to_string())
