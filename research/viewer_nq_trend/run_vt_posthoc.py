"""POST-HOC cost sensitivity (added after results were seen; logged in README). Not used for the verdict."""
import sys, os, json, numpy as np, pandas as pd
sys.path.insert(0, os.path.join(os.path.dirname(__file__), '..', '_common'))
import vt, rstats as S
W = {'OOS 2013-2019': ('2013-01-01', '2020-01-01'), 'IS 2020-2026': ('2020-01-01', '2026-11-01')}
out = {}
for m in ('US100', 'US500', 'GER40'):
    for lab, sl in (('1 tick 0.25pt/fill', 0.25), ('0.005% of price/fill (=1pt at 20k)', -0.00005)):
        for ex, tr in (('trailing', 'P'), ('simple exit', None)):
            t, d = vt.backtest(m, trail=tr, slip=sl)
            out[f'{m} {ex}, {lab}'] = {w: S.summary(t[(t.date >= a) & (t.date < b)]) for w, (a, b) in W.items()}
            if m == 'US100' and ex == 'trailing' and sl < 0:
                t.to_csv(f'{vt.OUT}/trades_US100_trailing_pctslip.csv', index=False)
                for w, (a, b) in W.items():
                    out[f'{m} {ex}, {lab}'][w]['boot'] = S.boot(t[(t.date >= a) & (t.date < b)], d[(d >= a) & (d < b)])
json.dump(out, open(f'{vt.OUT}/posthoc_costs.json', 'w'), indent=1, default=str)
for k, v in out.items():
    print(k); [print('   ', w, {x: v[w][x] for x in ('trades', 'netR', 'PF', 'win', 'maxDD_R', 'no_new_high_days', 'without_best5pct')}) for w in W]
