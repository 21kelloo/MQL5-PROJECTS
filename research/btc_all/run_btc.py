"""SAPSAN strategies + SmashDay on Dukascopy BTCUSD M1 BID+ASK (rules: SPEC.md). Usage: python3 run_btc.py REPO OUTDIR [FROM TO]"""
import os, sys, numpy as np, pandas as pd, warnings
warnings.filterwarnings('ignore')
root, out = sys.argv[1], sys.argv[2]; os.makedirs(out, exist_ok=True)
sys.path.insert(0, f'{root}/research/sapsan_bidask/code'); import ba_sims as B, others as O
B.SWAP_FRAC = 0.0                                   # SPEC: no swap, no commission (BTCUSD not in B.COMM -> 0)
d = B.load('BTCUSD', 'M1')
if len(sys.argv) > 4: d = d[(d.index >= sys.argv[3]) & (d.index < sys.argv[4])]
print('bars', len(d), d.index[0], d.index[-1], flush=True)
nas = pd.read_pickle(f'{B.DUKA}US100_M1A_bidask.pkl').close.loc['2020':'2026-10']
med = float(nas.median()); VBPCT = (40.0 / med * 100, 75.0 / med * 100)
print(f'NAS median 2020-26 {med:.1f} -> VB tp {VBPCT[0]:.4f} %, sl {VBPCT[1]:.4f} %', flush=True)
res = []
def keep(r, tag):
    r = r.copy(); r['strat'] = tag; res.append(r); print(f'{tag:4s}', B.stats(r), flush=True)
keep(B.run('RJ', d, 'BTCUSD', rs=100, re_=400, close_min=1140, fri_close=1135), 'R6')
for t in ('SD', 'GS', 'DC', 'NO', 'IB', 'RB'): keep(B.run(t, d, 'BTCUSD'), t)
B.MKT = 'BTCUSD'; bid = B.prepare(d); r = O.run_vaultbreak(bid, 0, pct=VBPCT); B.check_done(); keep(r, 'VB')
keep(B.run_atrcandle(d, 'BTCUSD'), 'AC')
B.MKT = 'BTCUSD'; keep(B.run_nasmom(d, 'BTCUSD'), 'NM')
pd.concat(res, ignore_index=True).to_csv(f'{out}/trades_sapsan_sd.csv.gz', index=False)
