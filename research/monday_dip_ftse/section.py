import sys, os
H = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, f'{H}/../_common')
from report import table, boots, kv, img, J
R = J(f'{H}/results/summary.json'); u = R['UK100 rules 1+2, +1pt/fill']['Author 2017-2026']
wd = {k.split(' rule')[0]: v for k, v in R.items() if 'by weekday' in k}
s = """<h2>3. Monday dip, FTSE 100 hourly (Strategylab reel)</h2>
<p><b>Rules (on-screen chips):</b> longs only, hourly. Rule 1: Mondays only + index weak + RSI(14) &lt; 40, stop 2.5 ATR, target 2R, out after 24 h.
Rule 2: price far below its 40-hour average + RSI &lt; 35, stop 2 ATR, target 2R, 24 h. Rule 3: secret (not tested).
Our definitions (pre-registered): "index weak" = close below the previous day's close; "far below" = close &lt; SMA40 - 2 x ATR(14).</p>
<div class="verdict fail"><b>Verdict: FAILS the pre-registered rule.</b> On FTSE 100, 2017-2026, rules 1+2 lose <b>-47.3R (PF 0.95)</b> after spread + 1 point per fill;
the median bootstrap path ends at -47R (only 19.5% of paths positive). Spread-only it is +45.6R but PF 1.05, under the 1.1 bar. None of the 135 threshold settings is positive in 2017-2026.
Only 1 of the 4 other indices (US30, +22R) is positive. The rules do beat random entries (which lose ~190R), so they pick better spots than chance - just not well enough to pay costs.</div>
<h3>Author's claims vs our test (FTSE 100, 2017 - Oct 2026)</h3><table><tr><th></th><th>Author (rules 1+2+secret 3)</th><th>Ours (rules 1+2, +1 pt/fill)</th></tr>
<tr><td>Trades</td><td>1,908</td><td>""" + f"{u['trades']:,}" + """</td></tr><tr><td>Win rate</td><td>50.8%</td><td>""" + f"{u['win']}%" + """</td></tr>
<tr><td>Return at 0.75% risk</td><td>+312.9%</td><td class="neg">""" + f"{u['ret_pct']}%" + """</td></tr><tr><td>Max drawdown</td><td>12%</td><td class="neg">""" + f"{u['maxDD_pct']}%" + """</td></tr>
<tr><td>"Thresholds chosen on the same years"</td><td>admitted</td><td>0/135 nearby settings profitable</td></tr></table>
<div class="note"><b>The one thing that survives:</b> rule 1 alone (the actual "Monday dip") is <b>+18.2R, PF 1.11</b> on FTSE 2017-2026 at +1 pt (+35R, PF 1.23 spread-only),
and Monday is the only profitable weekday for rule 1 on FTSE. But it is only ~35 trades a year, and went 2,001 days without a new high. Not on DAX/S&amp;P (author's claim of the dip
"showing up" there is not supported for trading).</div><h3>Equity curves</h3>""" + img(f'{H}/results/equity.png') + img(f'{H}/results/luck_grid.png')
for k, t in (('UK100 rules 1+2, +1pt/fill', 'FTSE 100 rules 1+2, + 1 pt per fill (verdict run)'), ('UK100 rules 1+2, spread only', 'FTSE 100 rules 1+2, spread only'),
             ('UK100 rule 1 only, +1pt/fill', 'FTSE 100 rule 1 only (Monday dip), + 1 pt'), ('UK100 rule 2 only, +1pt/fill', 'FTSE 100 rule 2 only, + 1 pt')):
    s += table(R[k], t)
s += boots(R['UK100 rules 1+2, +1pt/fill'], 'Bootstrap and shuffles - FTSE rules 1+2, +1 pt (10,000 paths)')
s += kv(R['luck random entry UK100 1000'], 'Luck test - same number of trades at random hours, same exits, 1,000 runs (R)')
s += kv(R['grid135 UK100'], 'Overfitting - 135 settings (RSI1 35/40/45 x RSI2 30/35/40 x far 1-3 ATR x stop +-0.5 ATR), net R')
s += '<h4>Is Monday special? Rule 1 on each weekday, 2017-2026, net R (+1 pt)</h4><table><tr><th>Index</th>' + ''.join(f'<th>{d}</th>' for d in ['Mon', 'Tue', 'Wed', 'Thu', 'Fri']) + '</tr>'
s += ''.join(f'<tr><td>{m}</td>' + ''.join(f'<td class="{"pos" if v > 0 else "neg"}">{v}</td>' for v in x.values()) + '</tr>' for m, x in wd.items()) + '</table>'
for m in ('GER40', 'US500', 'US100', 'US30'): s += table(R[f'{m} rules 1+2, +1pt/fill'], f'{m} rules 1+2, + 1 pt (2013-2016 is out of sample)')
s += '<h4>Yearly net R (FTSE rules 1+2, +1 pt)</h4><table><tr>' + ''.join(f'<th>{y}</th>' for y in R['yearly_R_main']) + '</tr><tr>' + \
     ''.join(f'<td class="{"pos" if v > 0 else "neg"}">{v}</td>' for v in R['yearly_R_main'].values()) + '</tr></table>'
s += """<div class="note">Notes: for FTSE the "2013-2016" row is 2016 only (our FTSE data starts Jan 2016; 2016 was meant as indicator warm-up and is shown for information, not used in the verdict).
Hourly bars: if one bar touched both stop and target, the stop was taken (conservative). Logged fix before this report: the day bootstrap was dropping intraday-timestamped trades; corrected.</div>"""
open(f'{H}/results/section.html', 'w', encoding='utf-8').write(s); print('section ok')
