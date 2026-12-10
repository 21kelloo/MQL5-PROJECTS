import os, sys, json, numpy as np, pandas as pd
import matplotlib; matplotlib.use('Agg'); import matplotlib.pyplot as plt
H = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, f'{H}/../_common'); import rstats as S
from report import table, boots, kv, img
O = f'{H}/results'; RUN = json.load(open(f'{O}/runs.json'))
T = lambda n: pd.read_csv(f'{O}/trades_{n}.csv', parse_dates=['date'])
E = lambda n: pd.read_csv(f'{O}/equity_{n}.csv', index_col=0, parse_dates=True).iloc[:, 0]
main, m26, flip, ask, s20, r1 = T('main_2020-now'), T('main_2026-now'), T('path_flipped'), T('Dukascopy_real_ask'), T('slippage_0-20_pts_entries+exits'), T('risk_1pct')
days = pd.date_range('2020-01-01', '2026-10-30', freq='B')
W = {'2020-2026': ('2020-01-01', '2026-11-01'), '2026 only': ('2026-01-01', '2026-11-01')}
blk = lambda t, bt=False: {w: dict(S.summary(t[(t.date >= a) & (t.date < b)], risk=0.01),
                                    **({'boot': S.boot(t[(t.date >= a) & (t.date < b)], days[(days >= a) & (days < b)])} if bt else {})) for w, (a, b) in W.items()}
ST = {'main': blk(main, True), 'flip': blk(flip), 'ask': blk(ask), 's20': blk(s20)}
# verdict per SPEC: positive net after $6 in run1 and run2, PF>1.1, median day-bootstrap positive
v = RUN['main 2020-now']; v26 = RUN['main 2026-now (fresh $10k)']; bmed = ST['main']['2020-2026']['boot']['day_boot_R']['p50']
WINS = v['ret_pct'] > 0 and v26['ret_pct'] > 0 and v['PF'] > 1.1 and v26['PF'] > 1.1 and bmed > 0
fig, ax = plt.subplots(3, 1, figsize=(11, 13))
for t, lab, c in ((main, 'MT5 OHLC path, sim spread 8-11 (main)', '#08519c'), (flip, 'path flipped', '#6baed6'), (s20, '+ random slippage 0-20 pts', '#e6550d'), (ask, 'Dukascopy real ask (stress)', '#d62728')):
    x = t.sort_values('close_t'); ax[0].plot(pd.to_datetime(x.close_t, unit='s'), x.R.cumsum(), label=lab, color=c)
ax[0].set_title('LH own set, XAUUSD M1 - cumulative R (1R = 400-point stop)'); ax[0].legend(); ax[0].axhline(0, color='k', lw=.6)
for n, lab in (('main_2020-now', '5% risk compounding (your setting), max 100 lots'), ('risk_1pct', '1% risk compounding, max 100 lots')):
    e = E(n); ax[1].plot(e.index, e.values, label=lab)
ax[1].set_yscale('log'); ax[1].legend(); ax[1].set_title('$10,000 start, equity (log scale) - the 100-lot cap makes growth linear later')
e = E('main_2026-now'); ax[2].plot(e.index, e.values, color='#08519c'); ax[2].set_yscale('log'); ax[2].set_title('2026 only: fresh $10,000 at 5% compounding (log scale)')
fig.tight_layout(); fig.savefig(f'{O}/equity.png', dpi=110)
yr = main.groupby(main.date.dt.year).R.sum().round(1).to_dict()
rows = ''.join(f"<tr><td>{k}</td><td>{x['trades']:,}</td><td>{x['win']}</td><td>{x['avgR']}</td><td>{x['PF']}</td><td>{x['avg_win_pts']}</td><td>{x['avg_loss_pts']}</td><td>{x['maxDD_eq_pct']}</td><td>{x['ret_pct']:,.0f}</td></tr>"
               for k, x in RUN.items() if not k.startswith('_'))
s = f"""<h2>4. Liquidity Hunter - your own set (XAUUSD M1)</h2>
<p><b>Settings (your request, SPEC.md 2026-12-06):</b> swing lookback 50/50 on M1, stop orders exactly at the swing high/low, session 03:00-21:00 Vantage time,
pending orders kept outside the session, max 7, SL 400 / TP 10,000 points, trailing start 50 / distance 20 points, London model off, 5% risk compounding,
raw spread 8-11 points, $6/lot commission. <b>Data: Dukascopy M1 bid/ask candles 2020 - 30 Oct 2026 (your decision: no tick data).</b></p>
<div class="verdict {'pass' if WINS else 'fail'}"><b>Pre-registered verdict: {'WINS' if WINS else 'DOES NOT WIN'} on one-minute candles</b> - positive after $6 commission 2020-2026
(PF {v['PF']}) and in 2026 alone (PF {v26['PF']}); median day-bootstrap path {bmed}R. It stays positive under every robustness change, the flipped intrabar path, 10 spread re-draws
and 0-20 points of random slippage.<br><b>But read the warnings below before trusting the size of these numbers.</b> One-minute candles cannot prove a 20-point trailing stop;
live execution is exactly where this EA is fragile - and your own live account already lost while demo won.</div>
<div class="note"><b>Warnings (why the $ figures are not believable as written):</b><ul>
<li><b>Execution decides this EA.</b> Average win is ~137 points against a 400-point loss, with 88% winners: the edge lives in the trailing exits. Each point of slippage
on a trail exit or a stop entry is taken straight off a small win. 0-20 points of random slippage already cuts avg R from {v['avgR']} to {RUN['slippage 0-20 pts entries+exits']['avgR']} and lifts drawdown to {RUN['slippage 0-20 pts entries+exits']['maxDD_eq_pct']}%.</li>
<li><b>Rollover and outage spreads.</b> With Dukascopy's real ask, two 100-lot buy stops filled at the 26 May 2026 rollover spike and lost -9.5R each; during March 2020 the
floating loss of 7 stacked positions passed 100% of the account. Pending orders are not deleted outside the session, so they CAN fill at rollover.</li>
<li><b>Session bug live:</b> the code checks the session with TimeGMT(). In the tester that equals server time; live it is real GMT, so live trades 03:00-21:00 GMT
(2-3 h earlier than your backtests).</li>
<li><b>Broker stop level:</b> the code widens the 20-point trail to the broker's minimum stop level if that is larger - on a broker with a 30-50 point stop level, this is a different strategy.</li>
<li><b>The $ numbers are fantasy at any size:</b> 5% compounding on 18,000 trades hits the 100-lot cap within months; real gold liquidity and broker limits stop that long before.
Read the R columns and the 2026 curve, not the final balance.</li></ul></div>
<h3>Equity curves</h3>{img(f'{O}/equity.png')}
<h4>All 27 runs (simulator output; return % at the run's own risk, with the 100-lot cap)</h4><table><tr><th>Run</th><th>Trades</th><th>Win %</th><th>Avg R</th><th>PF ($)</th>
<th>Avg win pts</th><th>Avg loss pts</th><th>Max DD % (equity, M1)</th><th>Return %</th></tr>{rows}</table>
{table(ST['main'], 'Main run in R (1R = 400 points; $ columns at 1% risk compounding, no lot cap)')}
{boots(ST['main'], 'Bootstrap and shuffles - main run (10,000 paths)')}
{table(ST['s20'], 'With random slippage 0-20 points on entries and exits')}
{table(ST['ask'], 'Dukascopy real ask (stress)')}
<h4>Yearly net R (main run)</h4><table><tr>{''.join(f'<th>{y}</th>' for y in yr)}</tr><tr>{''.join(f'<td class="{"pos" if x > 0 else "neg"}">{x}</td>' for x in yr.values())}</tr></table>
<div class="note"><b>What would actually settle it:</b> run this exact set in MT5 with <i>Every tick based on real ticks</i> on Vantage's own history (or the Dukascopy tick
downloader already in the repo), compare those trades with these, and keep the live micro account at small fixed risk until live fills match the test.</div>"""
open(f'{O}/section.html', 'w', encoding='utf-8').write(s)
json.dump({k: {w: {kk: vv for kk, vv in x.items()} for w, x in b.items()} for k, b in ST.items()}, open(f'{O}/summary_R.json', 'w'), indent=1, default=str)
print('WINS' if WINS else 'NO', 'median day boot', bmed, '| R main', {w: ST['main'][w]['netR'] for w in W}, '| yearly', yr)
