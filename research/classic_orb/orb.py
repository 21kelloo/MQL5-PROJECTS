"""Classic ORB on Dukascopy US100 M1 BID+ASK (rules: SPEC.md). Usage: python3 orb.py PKL OUTDIR"""
import os, sys, numpy as np, pandas as pd
src, out = sys.argv[1], sys.argv[2]; os.makedirs(out, exist_ok=True)
d = pd.read_pickle(src)
d = d[(d.high >= d.low) & (d.high_ask >= d.low_ask) & (d.open_ask >= d.open - 1e-9)]
d.index = d.index.tz_localize('UTC').tz_convert('America/New_York').tz_localize(None); d = d[~d.index.duplicated()]
for c in ('open', 'high', 'low', 'close'): d['m' + c] = (d[c] + d[c + '_ask']) / 2
rows, T = [], []
for N in (5, 15, 30):
    for cost in (True, False):
        tr = []
        for day, g in d.groupby(d.index.date):
            if pd.Timestamp(day).dayofweek >= 5: continue
            m = g.index.hour * 60 + g.index.minute
            rg = g[(m >= 570) & (m < 570 + N)]
            if len(rg) < max(3, int(N * 0.8)): continue
            hi, lo = rg.mhigh.max(), rg.mlow.min()
            if hi <= lo: continue
            s = g[(m >= 570 + N) & (m < 960)]
            if not len(s): continue
            BO, BH, BL = (s.open, s.high, s.low) if cost else (s.mopen, s.mhigh, s.mlow)
            AO, AH, AL = (s.open_ask, s.high_ask, s.low_ask) if cost else (s.mopen, s.mhigh, s.mlow)
            BO, BH, BL, AO, AH, AL = (x.values for x in (BO, BH, BL, AO, AH, AL))
            pos = 0; e = sl = 0.0; res = None
            for i in range(len(s)):
                if pos == 0:
                    up, dn = AH[i] >= hi, BL[i] <= lo
                    if up and dn: e = max(hi, AO[i]); res = -1.0; break          # both edges in one bar: count a full loss
                    if up: pos, e, sl = 1, max(hi, AO[i]), lo
                    elif dn: pos, e, sl = -1, min(lo, BO[i]), hi
                    else: continue
                    if (pos == 1 and BL[i] <= sl) or (pos == -1 and AH[i] >= sl): res = -1.0; break
                    continue
                if pos == 1:
                    if BO[i] <= sl: res = (BO[i] - e) / (e - lo); break
                    if BL[i] <= sl: res = (sl - e) / (e - lo); break
                else:
                    if AO[i] >= sl: res = (e - AO[i]) / (hi - e); break
                    if AH[i] >= sl: res = (e - sl) / (hi - e); break
            if res is None and pos != 0:
                aft = g[m >= 960]
                x = (aft.open.iloc[0] if pos == 1 else aft.open_ask.iloc[0]) if (len(aft) and cost) else \
                    (aft.mopen.iloc[0] if len(aft) else (s.close.iloc[-1] if pos == 1 else s.close_ask.iloc[-1]))
                res = pos * (x - e) / (e - lo if pos == 1 else hi - e)
            if res is not None: tr.append(dict(day=pd.Timestamp(day), N=N, cost=cost, R=res))
        x = pd.DataFrame(tr); T.append(x)
        for per, a, b in (('2013-2017', '2013', '2018'), ('2018-2021', '2018', '2022'), ('2022-2026', '2022', '2027')):
            r = x[(x.day >= a) & (x.day < b)].R.values; yrs = {'2013-2017': 4.6, '2018-2021': 4, '2022-2026': 4.83}[per]
            rows.append(dict(N=N, cost='real spread' if cost else 'no cost', period=per, n=len(r), win=round((r > 0).mean() * 100, 1),
                             PF=round(r[r > 0].sum() / -r[r <= 0].sum(), 2), R_yr=round(r.sum() / yrs, 1)))
            print(rows[-1], flush=True)
        print(N, cost, x.groupby(x.day.dt.year).R.sum().round(1).to_dict(), flush=True)
pd.DataFrame(rows).to_csv(f'{out}/summary.csv', index=False); pd.concat(T).to_csv(f'{out}/trades.csv.gz', index=False)
