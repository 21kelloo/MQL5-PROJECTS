"""Buy one BrightFunded 2-Step Classic 10k challenge on the first trading day of every month (Jan..Oct), from existing
trades only (no new backtest): SAPSAN (BrightFunded weights) + Liquidity Hunter V4.0 (1R split, 2.5R cap).
Rules (fundedtrading.com, checked 8 Jul 2026): phase 1 +10 %, phase 2 +5 %, daily loss $500 below the previous day's
end balance, static max loss $9,000, 5 trading days per phase, first payout 7 days after the first funded trade then
every 14 days, 80 % split, fee refunded with the first payout. Closed trades only (floating loss not modelled).
Usage: python3 prop_monthly.py REPO_ROOT OUTDIR"""
import sys, glob, numpy as np, pandas as pd

root, out = sys.argv[1], sys.argv[2]
FEE, SIZE, SPLIT = 95.0, 10000.0, 0.80
W = {'RJ': 1, 'RG': 0.5, 'AC': 0.5, 'DC': 1, 'GS': 0.5, 'SD': 0, 'IB_NAS': 1.5, 'IB_US500': 1.5, 'NO': 1, 'VB': 1, 'RB': 1, 'NM': 0.5}
s = pd.concat([pd.read_csv(f, parse_dates=['open', 'close']) for f in glob.glob(f'{root}/research/sapsan_bidask/results_2013/trades_m1l_*.csv')])
s = s[s.strat.isin(W)]; s['wR'] = s.R * s.strat.map(W)
lh = pd.read_csv(f'{root}/research/goldx9_presets/results/trades_MINE+CAP.csv.gz', parse_dates=['open', 'close'])
days = pd.bdate_range('2013-10-01', '2026-10-30')
dS = s[s.close >= '2013-10-01'].groupby(s.close.dt.normalize()).wR.sum().reindex(days, fill_value=0.0)
dL = lh[lh.close >= '2013-10-01'].groupby(lh.close.dt.normalize()).pct.sum().reindex(days, fill_value=0.0)
nS = s.groupby(s.close.dt.normalize()).size().reindex(days, fill_value=0)
nL = lh.groupby(lh.close.dt.normalize()).size().reindex(days, fill_value=0)


def account(R, active, start, end, rc, rf):
    """One account bought on `start`. R: daily R. Returns dict of outcome."""
    d = R[(R.index >= start) & (R.index <= end)]; a = active[d.index]
    phase, bal, tdays, payouts, refund = 1, SIZE, 0, 0.0, 0.0
    first_funded = None; next_pay = None; events = []
    i = 0; idx = d.index
    while i < len(idx):
        t = idx[i]; risk = rc if phase < 3 else rf
        prev = bal; pnl = d.iloc[i] * risk / 100 * SIZE; bal += pnl
        if a.iloc[i]: tdays += 1
        if phase == 3 and first_funded is None and a.iloc[i]:
            first_funded = t; next_pay = t + pd.Timedelta(days=7)
        if pnl <= -0.05 * SIZE or bal <= 0.90 * SIZE:
            return dict(status=f'breached in {"phase 1" if phase == 1 else "phase 2" if phase == 2 else "funded"}', when=t.date(),
                        payouts=payouts, refund=refund, balance=0.0)
        if phase < 3:
            tgt = 1.10 if phase == 1 else 1.05
            if bal >= tgt * SIZE and tdays >= 5:
                events.append(f'P{phase} passed {t.date()}')
                phase += 1; bal = SIZE; tdays = 0
        else:
            if next_pay is not None and t >= next_pay:
                if bal > SIZE:
                    payouts += (bal - SIZE) * SPLIT
                    if refund == 0: refund = FEE
                    bal = SIZE
                next_pay = next_pay + pd.Timedelta(days=14)
        i += 1
    st = {1: 'still in phase 1', 2: 'still in phase 2', 3: 'funded, alive'}[phase]
    return dict(status=st, when=None, payouts=payouts, refund=refund, balance=bal, events='; '.join(events))


def run(year, R, active, rc, rf, last_month=10):
    end = pd.Timestamp(f'{year}-10-30')
    rows = []
    for m in range(1, last_month + 1):
        st = pd.bdate_range(f'{year}-{m:02d}-01', periods=1)[0]
        r = account(R, active, st, end, rc, rf); r['bought'] = st.date(); rows.append(r)
    x = pd.DataFrame(rows)
    return x, dict(year=year, bought=len(x), fees=len(x) * FEE, payouts=round(x.payouts.sum(), 0), refunds=x.refund.sum(),
                   net=round(x.payouts.sum() + x.refund.sum() - len(x) * FEE, 0),
                   funded_alive=int((x.status == 'funded, alive').sum()), in_challenge=int(x.status.str.startswith('still').sum()),
                   breached=int(x.status.str.startswith('breached').sum()),
                   breached_funded=int((x.status == 'breached in funded').sum()))


active = (nS + nL) > 0
summ = []
for name, R in (('SAFE (SAPSAN + LH 1R)', dS + dL), ('2X LH (SAPSAN + LH 2R)', dS + 2 * dL), ('SAPSAN alone', dS)):
    x, sm = run(2026, R, active, 0.75, 0.25)
    x.to_csv(f'{out}/accounts_2026_{name.split()[0]}{"_LH2" if "2X" in name else ""}.csv', index=False)
    print(f'\n=== {name}, 2026 ===\n', x[['bought', 'status', 'when', 'payouts', 'refund', 'balance', 'events']].to_string(index=False))
    print(sm)
    for y in range(2014, 2027):
        _, sm = run(y, R, active, 0.75, 0.25); sm['plan'] = name; summ.append(sm)
Y = pd.DataFrame(summ); Y.to_csv(f'{out}/every_year.csv', index=False)
pd.set_option('display.width', 220)
print('\nSame plan started every January (accounts bought Jan..Oct, counted to 30 Oct):')
print(Y.pivot_table(index='year', columns='plan', values='net').to_string())
print(Y.pivot_table(index='year', columns='plan', values='funded_alive').to_string())
