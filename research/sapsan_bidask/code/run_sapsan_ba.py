"""Run every SAPSAN strategy on Dukascopy BID+ASK data.
Main test : M1 bid/ask 2020-01 .. 2026-10 (exact SAPSAN rules, real spread at every tick).
Long check: H1 bid/ask from the start of Dukascopy history for the strategies whose rules work on hourly bars.
Usage: python3 run_sapsan_ba.py m1 [SYM ...] | h1"""
import sys, os, time, warnings, pandas as pd, numpy as np
warnings.filterwarnings('ignore')
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import ba_sims as B

OUT = '/home/claude/fxresearch/sapsan/results/'; os.makedirs(OUT, exist_ok=True)
M1_JOBS = {
    'XAUUSD': [('SD', 'SD', {}), ('GS', 'GS', {}), ('RG', 'RG', dict(rs=100, re_=400, close_min=1140, fri_close=1135)),
               ('RG_B', 'RG', dict(rs=0, re_=300, close_min=1200, fri_close=1200)), ('DC', 'DC', {}), ('AC', 'AC', {})],
    'US100': [('VB', 'VB', {}), ('NO', 'NO', {}), ('IB_NAS', 'IB', {}), ('NM', 'NM', {})],
    'US500': [('IB_US500', 'IB', {})],
    'USDJPY': [('RJ', 'RJ', dict(rs=100, re_=400, close_min=1140, fri_close=1135)),
               ('RJ_B', 'RJ', dict(rs=0, re_=300, close_min=1200, fri_close=1200))],
    'GER40': [('RB', 'RB', {})],
}
H1_JOBS = {'XAUUSD': [('SD', 'SD', {}), ('GS', 'GS', {}), ('AC', 'AC', {})], 'GER40': [('RB', 'RB', dict(step=60))]}


def one(sym, tag, kind, kw, path):
    t0 = time.time()
    if kind == 'AC': r = B.run_atrcandle(path, sym)
    elif kind == 'NM': B.MKT = sym; r = B.run_nasmom(path, sym)
    else: r = B.run(kind, path, sym, **kw)
    r['strat'] = tag; r['sym'] = sym
    print(f'  {tag:9s} {sym:7s} {B.stats(r)}  ({time.time() - t0:.0f}s)', flush=True)
    return r


if __name__ == '__main__':
    mode = sys.argv[1]
    jobs = M1_JOBS if mode in ('m1', 'm1l') else H1_JOBS          # m1l = long history (M1L frames, 2008/2013 ..)
    syms = sys.argv[2:] or list(jobs)
    for sym in syms:
        path = B.load(sym, {'m1': 'M1', 'm1l': 'M1L'}.get(mode, 'H1'))
        print(sym, mode, len(path), path.index[0], path.index[-1], flush=True)
        res = [one(sym, tag, kind, kw, path) for tag, kind, kw in jobs[sym]]
        pd.concat(res).to_pickle(f'{OUT}{mode}_{sym}.pkl')
