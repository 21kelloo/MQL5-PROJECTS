import time, sys, os; sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import x9tick as X
t0 = time.time(); X.MONTHS = ['2026-01']
x, sk = X.run('vantage', 'SOLO'); print(round(time.time() - t0), 's', len(x), 'trades skipped', sk)
print(x.groupby('strat').agg(n=('R', 'size'), netR=('R', 'sum'), win=('R', lambda r: (r > 0).mean()), slip=('slip_pts', 'mean')).round(2))
print(x.why.value_counts().to_dict())
