"""FundingPips 1-Step Starter Edition 100K (rules from the user's screenshot, 13 Nov 2026) for SAPSAN + LH 2.5X,
existing trades only, closed trades only (floating loss not modelled).
Evaluation: +5 %, daily loss $1,000 (closed P/L of the day), trailing end-of-day max loss $3,000 below the highest
end-of-day balance, 6 months. Master: same limits; payouts unlock at +3 %, then each day with >= $200 profit
withdraw up to $1,000, 85 % split (withdrawals lower the high-water mark by the same amount).
Two readings of the trailing loss: it trails forever, or it stops once it reaches the starting balance.
Starts: every Monday, Oct 2013 .. Oct 2025.   Usage: python3 fundingpips.py REPO_ROOT OUTDIR"""
import sys, glob, numpy as np, pandas as pd
root, out = sys.argv[1], sys.argv[2]
W = {'RJ': 1, 'RG': 0.5, 'AC': 0.5, 'DC': 1, 'GS': 0.5, 'SD': 0, 'IB_NAS': 1.5, 'IB_US500': 1.5, 'NO': 1, 'VB': 1, 'RB': 1, 'NM': 0.5}
A, B = '2013-10-01', '2026-10-30'
days = pd.bdate_range(A, B)
s = pd.concat([pd.read_csv(f, parse_dates=['open', 'close']) for f in glob.glob(f'{root}/research/sapsan_bidask/results_2013/trades_m1l_*.csv')])
s = s[s.strat.isin(W)]; s['wR'] = s.R * s.strat.map(W)
l = pd.read_csv(f'{root}/research/goldx9_presets/results/trades_MINE+CAP.csv.gz', parse_dates=['open', 'close'])
g = lambda x, c: x[(x.close >= A) & (x.close < '2026-10-31')].groupby(x.close.dt.normalize())[c].sum().reindex(days, fill_value=0.0)
R = (g(s, 'wR') + 2.5 * g(l, 'pct')).values
SIZE = 100000.0


def evaluation(i0, risk, lock):
    bal = hwm = SIZE; end = days[i0] + pd.Timedelta(days=182)
    for i in range(i0, len(R)):
        if days[i] > end: return 'timeout', i
        p = R[i] * risk / 100 * SIZE; bal += p
        if p <= -1000: return 'fail daily', i
        floor = hwm - 3000
        if lock: floor = min(floor, SIZE)
        if bal <= floor: return 'fail max', i
        if bal >= SIZE * 1.05: return 'pass', i
        hwm = max(hwm, bal)
    return 'open', None


def master(i0, risk, lock, n=252):
    bal = hwm = SIZE; unlocked = False; paid = 0.0
    for i in range(i0, min(len(R), i0 + n)):
        p = R[i] * risk / 100 * SIZE; bal += p
        if p <= -1000: return 'fail daily', paid
        floor = hwm - 3000
        if lock: floor = min(floor, SIZE)
        if bal <= floor: return 'fail max', paid
        hwm = max(hwm, bal)
        if not unlocked and bal >= SIZE * 1.03: unlocked = True
        if unlocked and bal - SIZE >= 200:
            w = min(bal - SIZE, 1000.0); bal -= w; hwm -= w; paid += 0.85 * w
    return 'alive', paid


starts = [i for i, t in enumerate(days) if t.dayofweek == 0 and t <= pd.Timestamp('2025-10-30')]
rows = []
for lock in (False, True):
    for risk in (0.05, 0.075, 0.1, 0.125, 0.15, 0.2, 0.25):
        ev = [evaluation(i, risk, lock) for i in starts]
        st = np.array([e[0] for e in ev])
        dd = [(days[e[1]] - days[i]).days for i, e in zip(starts, ev) if e[0] == 'pass']
        ms = [master(e[1] + 1, risk, lock) for e in ev if e[0] == 'pass' and e[1] + 1 < len(R)]
        alive = np.mean([m[0] == 'alive' for m in ms]) * 100 if ms else 0
        paid = np.mean([m[1] for m in ms]) if ms else 0
        exp = (st == 'pass').mean() * paid - 99
        rows.append(dict(trailing='stops at start balance' if lock else 'trails forever', risk_per_R=risk,
                         pass_pct=round((st == 'pass').mean() * 100, 1), fail_daily_pct=round((st == 'fail daily').mean() * 100, 1),
                         fail_max_pct=round((st == 'fail max').mean() * 100, 1), timeout_pct=round((st == 'timeout').mean() * 100, 1),
                         median_days_to_pass=int(np.median(dd)) if dd else None,
                         master_alive_12m_pct=round(alive, 1), avg_payout_12m=round(paid, 0), expected_per_99_fee=round(exp, 0)))
T = pd.DataFrame(rows); T.to_csv(f'{out}/fundingpips_100k.csv', index=False)
pd.set_option('display.width', 250); print(T.to_string(index=False))
print('\nworst days in R:', np.sort(R)[:5].round(1), '| max DD R:', round(float((np.maximum.accumulate(np.cumsum(R)) - np.cumsum(R)).max()), 1))
