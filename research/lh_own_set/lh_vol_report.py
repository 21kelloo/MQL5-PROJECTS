"""SPEC_v3_volfilter.md page (ticks only) -> results_vol/section.html"""
import os, sys, json, pandas as pd
import matplotlib; matplotlib.use('Agg'); import matplotlib.pyplot as plt
H = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, f'{H}/../_common'); import rstats as S
from report import img, boots
O = f'{H}/results_vol'; R = {r['name']: r for r in json.load(open(f'{O}/ticks.json'))}; TH = json.load(open(f'{O}/thresholds.json'))
C = {r['name']: r for r in json.load(open(f'{O}/confirm.json'))}
TOOLS = ['ADR5', 'ADR14', 'HR24']; PCT = [20, 35, 50, 65, 80]
names = ['base'] + [f'{t}_p{p}' for t in TOOLS for p in PCT]
lab = lambda n: 'Your set, no filter' if n == 'base' else f"{n.split('_')[0]} &ge; {TH[n.split('_')[0]][n.split('_p')[1]]}% (train p{n.split('_p')[1]})"
cols = [('trades', 'Trades'), ('days_traded', 'Days traded'), ('ret_pct', 'Return %'), ('maxDD_eq_pct', 'Max DD %'), ('netR', 'Net R'), ('PF', 'PF'), ('win', 'Win %'),
        ('edge_pts', 'Edge / trade (pts)'), ('netR_cost10', 'Net R +10 pts cost'), ('netR_cost20', 'Net R +20 pts cost')]
def tab(per):
    h = f'<table><tr><th>{per}</th>' + ''.join(f'<th>{c}</th>' for _, c in cols) + '</tr>'
    for n in names:
        r = R[f'{per}_{n}']; h += f'<tr{" style=font-weight:700" if n == "base" else ""}><td>{lab(n)}</td>'
        for k, _ in cols:
            v = r[k]; c = ('pos' if (v or 0) > (1.1 if k == 'PF' else 0) else 'neg') if k in ('ret_pct', 'netR', 'PF', 'edge_pts', 'netR_cost10', 'netR_cost20') else ''
            h += f'<td class="{c}">{"" if v is None else (f"{v:,}" if isinstance(v, (int, float)) else v)}</td>'
        h += '</tr>'
    return h + '</table>'
fig, ax = plt.subplots(1, 2, figsize=(12, 4.5))
for a, per in zip(ax, ('TRAIN', 'TEST')):
    for t, c in zip(TOOLS, ('#08519c', '#e6550d', '#31a354')):
        a.plot(PCT, [R[f'{per}_{t}_p{p}']['edge_pts'] or 0 for p in PCT], 'o-', color=c, label=t)
    a.axhline(R[f'{per}_base']['edge_pts'], color='k', ls='--', label='no filter'); a.axhline(20, color='r', lw=.8, ls=':', label='~20 pts live costs')
    a.set_xlabel('filter strictness (train percentile skipped)'); a.set_ylabel('edge per trade, points'); a.set_title(per); a.legend(fontsize=8)
fig.tight_layout(); fig.savefig(f'{O}/edge.png', dpi=105); plt.close(fig)
tb, ts_ = R['TRAIN_base'], R['TEST_base']
s = f"""<h2>Volatility filter for Liquidity Hunter (Vantage ticks 2026) - SPEC_v3_volfilter.md</h2>
<p class="small">Tick test only. Written before any filtered run. Your set unchanged; the filter only blocks NEW orders while gold is quiet.</p>
<p><b>Volatility tools</b> (completed periods only, in % of price): <b>ADR5</b> = average daily high-low range of the last 5 Vantage days; <b>ADR14</b> = last 14 days;
<b>HR24</b> = average H1 range of the last 24 hours. Thresholds = 20/35/50/65/80th percentile of each tool in TRAIN (Jan-Jun), frozen.
<b>TRAIN Jan 1 - Jun 30, TEST Jul 1 - Dec 8</b>, fresh $10,000 at 5% risk each.</p>
<div class="verdict fail"><b>Verdict: no filter selected - "no improvement".</b> On TRAIN your unfiltered set had the highest return ({tb['ret_pct']:,}%); every filter skipped
profitable trades. On TEST no filter beat the unfiltered return ({ts_['ret_pct']:,}%). The best TEST profit factor (ADR14 p35: PF {R['TEST_ADR14_p35']['PF']}, edge {R['TEST_ADR14_p35']['edge_pts']} pts/trade)
only lifts the edge from {ts_['edge_pts']} to ~24 points - after ~20 points of live costs it is still about zero.</div>
<div class="note"><b>What it means:</b> volatility is the engine of this EA (Jan-Mar, daily range ~3.5% of price: edge 57 pts/trade), but a filter cannot create edge in a calm market -
from July gold was calm almost all the time, so strict filters simply stopped trading (0-27 trades) and the trades they allowed earned the same thin ~20 pts.
The useful rule is a <i>regime switch</i>, not a filter: run the EA only in wild gold markets and accept long idle periods. That idea (relative volatility, e.g. today vs the last 3 months) is new and would need its own pre-registered test.</div>
{img(f'{O}/edge.png')}<h4>TRAIN (Jan-Jun) - selection window</h4>{tab('TRAIN')}<h4>TEST (Jul-Dec 8) - never seen by the selection</h4>{tab('TEST')}
<h4>Confirmation on Dukascopy ticks 2026 (real ask)</h4><p>Not needed for a verdict (no filter selected). For the record, your set on Dukascopy ticks Jan-Dec: {C['DUKA_FULL_base']['ret_pct']}%, PF {C['DUKA_FULL_base']['PF']},
edge {C['DUKA_FULL_base']['edge_pts']} pts/trade. The 2020-2025 candle confirmation is also moot and stays off this page (candles are on page 1).</p>"""
open(f'{O}/section.html', 'w', encoding='utf-8').write(s); print('ok')
