import sys, os, json
H = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, f'{H}/_common')
from report import build, build_pages, table, boots, kv, img, J
V = J(f'{H}/viewer_nq_trend/results/summary.json'); VP = J(f'{H}/viewer_nq_trend/results/posthoc_costs.json')
B = J(f'{H}/premarket_box_nq/results/summary.json')
MD = f'{H}/monday_dip_ftse/results/summary.json'
sec = []
sec.append("""<h2>Summary</h2><table><tr><th>Strategy</th><th>Source</th><th>Pre-registered verdict</th><th>One line</th></tr>
<tr><td>1. Viewer Nasdaq trend (5-min)</td><td>Algovibes YouTube, 6 Dec 2026</td><td class="neg">FAILS</td><td>Real but thin edge after 2020; loses before 2020 once costs are in; 2.3-4.5 years without a new equity high.</td></tr>
<tr><td>2. Pre-market box breakout (Nasdaq)</td><td>Strategylab reel DgqTVpQR2xv</td><td class="neg">FAILS</td><td>Profit is almost all 2023-2026; 2013-2015 is no better than coin-flip direction; US500/GER40 lose.</td></tr>
<tr><td>3. Monday dip (FTSE 100, hourly)</td><td>Strategylab reel Derxl2mFa7u</td><td class="neg">FAILS</td><td>Loses after costs on FTSE 2017-2026; 0/135 settings profitable; only the pure Monday rule shows a faint edge.</td></tr>
<tr><td>4. Liquidity Hunter, your own set (gold M1)</td><td>Your EA V2.4, SPEC 6 Dec 2026</td><td class="pos">WINS on M1 candles</td><td>Positive every year and under every stress tested - but its edge lives in a 20-point trailing exit that candles cannot verify; execution risk is high.</td></tr></table>
<div class="note"><b>Speed on this PC:</b> full suite for strategy 1 (14 backtests, 81-setting grid, 1,000 luck runs, 10,000-path bootstraps) took """ + str(V['timing_seconds']) + """ s; strategy 2 took """ + str(B['timing_seconds']) + """ s. Loading 13 years of US100 minute data: 4.5 s (cached).</div>""")

# ---------- 1 viewer
sec.append("""<h2>1. Viewer Nasdaq trend strategy (Algovibes)</h2>
<p><b>Rules (video description):</b> 5-min candles, NY time. Long when close &gt; rising 16-period average, close breaks the high of the previous 8 candles,
efficiency ratio(20) &gt; 0.40, close above the noise band (Beat the Market, 2024); entries 09:40-15:00; stop 2&times;ATR(14), trailing 3.5&times;ATR(14), flat 15:55. Shorts mirrored.</p>
<div class="verdict fail"><b>Verdict: FAILS the pre-registered rule.</b> 2013-2019 (never tested by the author) loses <b>-89.2R, PF 0.85</b> after spread + 1 point per fill.
2020-2026 is positive (+92.1R, PF 1.18) and beats 99.8% of random-direction runs, so the signal is not pure luck - but the edge is thin, it does not survive older years once
realistic costs are in, and the equity curve goes years without a new high (833 days in 2020-2026; 2,384 days in 2013-2019), far outside the 2-month recovery rule.</div>
<h3>Author's claims vs our test</h3><table><tr><th></th><th>Author (CME futures, 2020 - Nov 2026)</th><th>Ours (Dukascopy US100 CFD, 2020 - Oct 2026)</th></tr>
<tr><td>Base cost</td><td>1 tick (0.25 pt) per fill + commission</td><td>spread + 0.25 pt/fill: <b>+120.7R, PF 1.24, 1,066 trades</b></td></tr>
<tr><td>Result</td><td>+197R, PF 1.40, 1,020 trades, every year positive</td><td>2020 was <b>-4.2R</b> (not every year positive)</td></tr>
<tr><td>1 full point per fill</td><td>+157R</td><td>+92.1R, PF 1.18</td></tr>
<tr><td>Simpler exit (stop + 15:55)</td><td>+270R, max DD 16R</td><td>+129.7R at 0.25 pt (max DD 13.9R); +98.3R at 1 pt</td></tr>
<tr><td>Random direction</td><td>median +60R, best +131R (100 runs)</td><td>median -10R, 95th pct +54R, best +136.7R (1,000 runs) - real beats 99.8%</td></tr>
<tr><td>80 settings</td><td>all profitable, worst +120R</td><td>81/81 profitable 2020-2026 (worst +53.8R) but <b>0/81 profitable 2013-2019</b> at 1 pt</td></tr>
<tr><td>Other indices</td><td>S&amp;P +135R, Dow +47R, Russell -104R</td><td>US500: -85R at 1 pt, +61R at 0.25 pt; GER40 about flat</td></tr>
<tr><td>Without best 5% of trades</td><td>-48R</td><td>-110.8R (2020-2026, 1 pt)</td></tr>
<tr><td>Longest time without new high</td><td>304 days</td><td>833 days (2020-2026, 1 pt); 522 days at 0.25 pt</td></tr></table>
<h3>Equity curves</h3>""" + img(f'{H}/viewer_nq_trend/results/equity.png') + img(f'{H}/viewer_nq_trend/results/luck_grid.png') +
table(V['US100 trailing, spread+1pt/fill'], 'US100 trailing exit - spread + 1 pt per fill (verdict run)') +
table(V['US100 trailing, spread+0pt/fill'], 'US100 trailing exit - spread only') +
table(V['US100 trailing, spread+2pt/fill'], 'US100 trailing exit - spread + 2 pt per fill (stress)') +
table(V['US100 simple exit (2ATR stop + 15:55), +1pt'], 'US100 simple exit - spread + 1 pt per fill') +
boots(V['US100 trailing, spread+1pt/fill'], 'Bootstrap and shuffles - trailing, +1 pt (10,000 paths)') +
kv(V['luck_random_direction_1000'], 'Luck test - same entries, random direction, 1,000 runs (R)') +
kv(V['grid81'], 'Overfitting - 81 settings (SMA 12/16/20 x breakout 6/8/10 x ER 0.3/0.4/0.5 x trail 3/3.5/4), net R') +
table(V['US500 trailing, +1pt'], 'US500 trailing, +1 pt') + table(V['GER40 trailing, +1pt'], 'GER40 trailing, +1 pt (Frankfurt session)') +
'<h4>Yearly net R (US100 trailing, +1 pt)</h4><table><tr>' + ''.join(f'<th>{y}</th>' for y in V['yearly_R_trailing_+1pt']) + '</tr><tr>' +
''.join(f'<td class="{"pos" if v > 0 else "neg"}">{v}</td>' for v in V['yearly_R_trailing_+1pt'].values()) + '</tr></table>' +
"""<h3>Findings logged after results (not used for the verdict)</h3><div class="note"><ul>
<li><b>The 16-period average rule does nothing.</b> Once a candle breaks the 8-bar high with ER &gt; 0.40 and closes outside the noise band, the average is always already rising and below price - SMA and EMA versions give identical trades. Three rules, not four.</li>
<li><b>Fixed-point costs are unfair across eras.</b> 1 point was ~1/6 of a 5-min ATR when Nasdaq traded near 4,000 (2014) but ~1/30 near 20,000. With the author's 1 tick or a price-scaled cost (0.005% = 1 pt at 20,000),
2013-2019 becomes <b>+38R to +51R, PF 1.08</b> - positive, but still below the PF 1.1 bar, with 1,000-1,700 days without a new high.</li></ul></div>""" +
table(VP['US100 trailing, 0.005% of price/fill (=1pt at 20k)'], 'POST-HOC: US100 trailing, cost = 0.005% of price per fill') +
table(VP['US100 trailing, 1 tick 0.25pt/fill'], "POST-HOC: US100 trailing, author's cost (0.25 pt per fill)") +
table(VP['US100 simple exit, 1 tick 0.25pt/fill'], "POST-HOC: US100 simple exit, author's cost"))

# ---------- 2 box
sec.append("""<h2>2. Pre-market box breakout, Nasdaq (Strategylab reel)</h2>
<p><b>Rules (reel audio + frames):</b> box = high/low 09:00-09:30 NY; after 09:30 the first 5-min close outside the box -&gt; trade that way; stop at the other side of the box;
target 3R; else close at end of day; no breakout by 10:30 -&gt; no trade. Filter: longs only when 15-min SMA50 &gt; SMA200, shorts only below.</p>
<div class="verdict fail"><b>Verdict: FAILS the pre-registered rule.</b> 2013-2015 (before the author's data) loses <b>-84.7R, PF 0.65</b> and beats only 40.5% of random-direction runs.
2016-2022 is barely positive (+22.3R, PF 1.04; only 68% of bootstrap paths end positive). Almost all the profit is 2023-2026 (+92.5R, PF 1.29). US500 and GER40 lose with the same rules.</div>
<h3>Author's claims vs our test (2016 - Oct 2026, filtered, 1 point per trade)</h3><table><tr><th></th><th>Author</th><th>Ours</th></tr>
<tr><td>Trades</td><td>1,171</td><td>1,346</td></tr><tr><td>Win rate</td><td>37.3%</td><td>34.5%</td></tr>
<tr><td>Expectancy</td><td>+0.17R</td><td>+0.085R</td></tr><tr><td>Profit factor</td><td>1.26</td><td>1.13</td></tr>
<tr><td>Max drawdown, filtered / unfiltered</td><td>26R / 41R</td><td>36.6R / 75.0R (filter does halve it - confirmed)</td></tr>
<tr><td>Both halves positive</td><td>yes</td><td>yes, but 2016-2022 only +22.3R (PF 1.04)</td></tr>
<tr><td>16 versions (target x close time) positive</td><td>16/16</td><td>16/16 in 2016-2026, <b>0/16 in 2013-2015</b></td></tr></table>
<h3>Equity curves</h3>""" + img(f'{H}/premarket_box_nq/results/equity.png') + img(f'{H}/premarket_box_nq/results/luck_grid.png') +
table(B['US100 filtered, +1pt/trade (author cost)'], 'US100 filtered - spread + 1 pt per trade (verdict run, author cost)') +
table(B['US100 unfiltered, +1pt/trade'], 'US100 unfiltered - spread + 1 pt per trade') +
table(B['US100 filtered, spread only'], 'US100 filtered - spread only') + table(B['US100 filtered, +1pt/fill'], 'US100 filtered - + 1 pt per fill (stress)') +
table(B['US100 filtered, first allowed breakout (variant)'], 'Variant: take the first breakout the filter allows') +
boots(B['US100 filtered, +1pt/trade (author cost)'], 'Bootstrap and shuffles - filtered, author cost (10,000 paths)') +
kv(B['luck_random_direction_1000 (mirrored, same stop distance)'], 'Luck test - same entries, random direction, same stop distance, 1,000 runs (R)') +
kv(B['grid16'], "Author's 16 versions - target 2.5/3/3.5/4R x close 12:00/14:00/15:00/15:55, net R") +
table(B['US500 filtered, +0.25pt/trade'], 'US500 filtered') + table(B['GER40 filtered, +1pt/trade'], 'GER40 filtered (box 08:30-09:00 Frankfurt)') +
'<h4>Yearly net R (US100 filtered, author cost)</h4><table><tr>' + ''.join(f'<th>{y}</th>' for y in B['yearly_R_filtered']) + '</tr><tr>' +
''.join(f'<td class="{"pos" if v > 0 else "neg"}">{v}</td>' for v in B['yearly_R_filtered'].values()) + '</tr></table>' +
"""<div class="note">Logged change: the first luck test flipped direction but kept the box-edge stop, which puts the stop next to the entry and produced meaningless results (-1,967R).
It was replaced before the verdict with a mirrored trade at the same stop distance.</div>""")

if os.path.exists(MD): sec.append(open(f'{H}/monday_dip_ftse/results/section.html', encoding='utf-8').read())
else: sec.append('<h2>3. Monday dip, FTSE 100</h2><p><i>Running: FTSE 100 hourly data is still downloading from Dukascopy. This section will be added.</i></p>')
LH = f'{H}/lh_own_set/results/section.html'
if os.path.exists(LH): sec.append(open(LH, encoding='utf-8').read())
TK = f'{H}/lh_own_set/results_tick/section.html'; V4 = f'{H}/lh_own_set/results_v4/section.html'
tick = [open(TK, encoding='utf-8').read()] if os.path.exists(TK) else ['<h2>Liquidity Hunter on real ticks</h2><p><i>Running - this page fills in when the tick grid finishes.</i></p>']
print(build_pages([('candles', 'Page 1 - Four strategies (candle data)', sec), ('lh-ticks', 'Page 2 - Liquidity Hunter on real ticks (Vantage)', tick), ('lh-vol', 'Page 3 - LH volatility filter (ticks)', [open(f'{H}/lh_own_set/results_vol/section.html', encoding='utf-8').read()]), ('lh-v4', 'Page 4 - LH new design: M15/M30/H1 + RV switch (ticks)', [open(V4, encoding='utf-8').read() if os.path.exists(V4) else '<h2>Running</h2>']), ('sapsan-lh', 'Page 5 - SAPSAN LH, all 9 strategies (ticks)', [open(f'{H}/sapsan_lh_ticks/results/section.html', encoding='utf-8').read()]), ('m15-spread', 'Page 6 - M15 design: spread stress, fixed $ (ticks)', [open(f'{H}/lh_own_set/results_v6/section.html', encoding='utf-8').read()]), ('v7', 'Page 7 - M15/M30/H1 re-selected on 2024-25, OOS 2026 (ticks)', [open(f'{H}/lh_own_set/results_v7/section.html', encoding='utf-8').read()]), ('cards', 'Page 8 - Reel cards: Turnaround Tuesday, IBS, ATR Candle (candles)', [open(f'{H}/reel_cards_tt_ibs_ac/results/section.html', encoding='utf-8').read()]), ('gc', 'Page 9 - v7 design on GC futures (1-min bars, indicative only)', [open(f'{H}/lh_gc_v8/results/section.html', encoding='utf-8').read()])],
                  f'{H}/REPORT_2026-12-09.html', 'Strategy tests - 9 Dec 2026',
                  'Page 1 uses Dukascopy bid/ask candles; page 2 uses your Vantage raw-spread ticks. The two pages are separate tests and are never mixed.'))
