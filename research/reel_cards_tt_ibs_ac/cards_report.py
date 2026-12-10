import json, os, sys
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '_common')); from report import img
H = os.path.dirname(os.path.abspath(__file__)); S = json.load(open(f'{H}/results/summary.json'))
YRS = [str(y) for y in range(2016, 2027)]
def tab(title, unit, rows):
    h = f'<h4>{title}</h4><table><tr><th>Version</th><th>Trades</th><th>Net {unit}</th><th>PF</th><th>Win %</th><th>Max DD {unit}</th><th>2016-20</th><th>2021-26</th><th>Years +</th><th>Pass</th>' + ''.join(f'<th>{y[2:]}</th>' for y in YRS) + '</tr>'
    for lab, s in rows:
        c = lambda v: 'pos' if v > 0 else 'neg'
        h += (f"<tr><td>{lab}</td><td>{s['trades']}</td><td class={c(s['net'])}>{s['net']:,.1f}</td><td class={c(s['PF']-1)}>{s['PF']}</td><td>{s['win']}</td><td>{s['maxDD']}</td>"
              f"<td class={c(s['h2016_20'])}>{s['h2016_20']}</td><td class={c(s['h2021_26'])}>{s['h2021_26']}</td><td>{s['yrs_pos']}</td><td class={'pos' if s['PASS'] else 'neg'}>{'PASS' if s['PASS'] else 'FAIL'}</td>"
              + ''.join(f"<td class={c(s['yearly'].get(y, 0))}>{s['yearly'].get(y, 0):.0f}</td>" for y in YRS) + '</tr>')
    return h + '</table>'
T = S['TT_GER40']; L = {'A_card_below_SMA40': 'A - card: Monday close below SMA40', 'B_classic_Monday_down': 'B - classic: Monday closes down', 'C_both': 'C - both conditions'}
s = """<h2>Reel cards: Turnaround Tuesday, IBS, ATR Candle (candle data, 2016-2026) - reel_cards_tt_ibs_ac/SPEC.md</h2>
<p class=small>Candle test only (Dukascopy M1 bid/ask), not ticks. Rules and pass bar written before the run. Costs: entry at ask, exit at bid, plus slippage.</p>
<div class="verdict pass"><b>All three cards pass.</b> Turnaround Tuesday on DAX is real (PF 1.71, 10 of 11 years positive, both halves positive).
IBS: the card's settings beat SAPSAN's on both Nasdaq and S&amp;P. ATR Candle: SAPSAN already uses the card's rules; ATR200 is the best of the three ATR lengths.</div>"""
s += '<h3>Equity curves</h3>' + img(f'{H}/results/eq_tt.png') + "<p class=small>Turnaround Tuesday: about 40% of the card rule's profit comes from two crash rebounds (Mar 2020 and Apr 2025). Between them it climbs slowly, with flat stretches of 1-2 years.</p>" + img(f'{H}/results/eq_ibs_US100.png') + img(f'{H}/results/eq_ibs_US500.png') + img(f'{H}/results/eq_ac.png')
s += tab('Turnaround Tuesday - GER40, buy Monday Xetra close, sell Tuesday Xetra close (points)', 'pts', [(L[k], v['points']) for k, v in T.items()])
s += tab('Same, in % of price (fair across years)', '%', [(L[k], v['pct']) for k, v in T.items()])
for sym in ('US100', 'US500'):
    s += tab(f'IBS - {sym} daily (R = points / ATR20)', 'R', [({'CARD': 'Card settings', 'SAPSAN_both': 'SAPSAN default (long + short)', 'SAPSAN_longonly': 'SAPSAN long only'}[k], v['R']) for k, v in S[f'IBS_{sym}'].items()])
s += tab('ATR Candle breakout - XAUUSD H1 (R = SL units)', 'R', [(k.replace('_', ' '), v['R']) for k, v in S['AC_XAUUSD_H1'].items()])
s += """<div class=note><b>Why the IBS card wins:</b> it exits as soon as IBS turns high (average hold 1.6 days) and has no stop, no shorts and no SMA200 filter.
SAPSAN's shorts add trades but lower PF; its 2xATR stop cuts winners that would have recovered. Suggested SAPSAN change: long only, exit on IBS high, no hard stop (or a wide catastrophe stop only).
<b>Turnaround Tuesday caveat:</b> about 18 trades a year, a 1,730-point max drawdown, and 2018 and 2024 were flat - a small add-on, not a core strategy.
<b>ATR Candle:</b> 17% win rate with 7:1 reward - long losing streaks are normal; max DD 44R.</div>"""
open(f'{H}/results/section.html', 'w', encoding='utf-8').write(s); print('ok')
O = json.load(open(f'{H}/results/ibs_grid.json'))
g = """<h3>IBS grid: exit x 200-day filter x stop x direction (Addendum A, 96 runs)</h3><p class=small>R = points / ATR20. nd = net / max drawdown. big = trades worse than -2R. Bold = your live set (US500, both directions).</p>
<table><tr><th>Exit | SMA200 | stop | direction</th>""" + ''.join(f'<th>{s} {c}</th>' for s in ('US100', 'US500') for c in ('net', 'PF', 'maxDD', 'nd', 'worst', 'big', 'years+')) + '<th>pass both</th></tr>'
for k, v in O.items():
    st = ' style="font-weight:bold"' if k == 'SAPSAN|sma1|stop2|both' else ''
    g += f'<tr{st}><td>{k}</td>' + ''.join(f"<td class={'pos' if v[s]['net'] > 0 else 'neg'}>{v[s]['net']}</td><td>{v[s]['PF']}</td><td>{v[s]['maxDD']}</td><td>{v[s]['nd']}</td><td>{v[s]['worst']}</td><td>{v[s]['big']}</td><td>{v[s]['yrs']}</td>" for s in ('US100', 'US500')) + f"<td>{'PASS' if v['US100']['PASS'] and v['US500']['PASS'] else ''}</td></tr>"
g += """</table><div class=note><b>Findings.</b>
<ul>
<li><b>Shorts</b> lose without the filter (−15R to −61R) and only break even with it (PF 1.0-1.1). Dropping them roughly halves the drawdown.</li>
<li><b>The 200-day filter hurts longs:</b> it skips profitable dips that happen in downtrends.</li>
<li><b>A 2×ATR stop</b> costs about 18R on Nasdaq; a 4×ATR stop costs little and caps the worst trade near −5R.</li>
<li><b>Pre-set winner (best net/DD on both indices):</b> SAPSAN exit, no filter, no stop, long only. US100 +80.7R, PF 2.38, DD 5.5R; US500 +53.7R, PF 1.71, DD 8.1R.</li>
<li><b>Caveat:</b> this is the best of 48 settings picked on the full 2016-2026 sample. Both halves are positive, but there is no untouched test period.</li>
</ul></div>"""
s2 = open(f'{H}/results/section.html', encoding='utf-8').read(); open(f'{H}/results/section.html', 'w', encoding='utf-8').write(s2 + g)
