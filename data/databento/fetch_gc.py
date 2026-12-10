"""Download GC (CME gold futures) 2020-01-01 -> 2026-12-09 from Databento GLBX.MDP3: front (GC.v.0) and next (GC.v.1) contract,
ohlcv-1m + bbo-1m, one .dbn.zst file per year and schema. Key from DATABENTO_API_KEY (never stored). Skips files already present."""
import os, sys, databento as db
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'GC'); os.makedirs(OUT, exist_ok=True)
c = db.Historical(os.environ['DATABENTO_API_KEY']); total = 0.0
for sym in ('GC.v.0', 'GC.v.1'):
    for sch in ('ohlcv-1m', 'bbo-1m'):
        for y in range(2020, 2027):
            s, e = f'{y}-01-01', (f'{y + 1}-01-01' if y < 2026 else '2026-12-09')
            p = f'{OUT}/{sym}_{sch}_{y}.dbn.zst'
            if os.path.exists(p) and os.path.getsize(p) > 0: print('have', p, flush=True); continue
            cost = c.metadata.get_cost(dataset='GLBX.MDP3', symbols=[sym], stype_in='continuous', schema=sch, start=s, end=e)
            c.timeseries.get_range(dataset='GLBX.MDP3', symbols=[sym], stype_in='continuous', schema=sch, start=s, end=e, path=p)
            total += cost; print(f'{sym} {sch} {y}: ${cost:.2f}  {os.path.getsize(p)/1e6:.1f} MB   running total ${total:.2f}', flush=True)
print('FETCH_DONE total $%.2f' % total)
