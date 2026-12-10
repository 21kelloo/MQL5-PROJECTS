import os, sys, json, numpy as np, pandas as pd
import matplotlib; matplotlib.use('Agg'); import matplotlib.pyplot as plt
H = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, f'{H}/../_common'); from report import img
O = f'{H}/results_v6'; R = {r['name']: r for r in json.load(open(f'{O}/results.json'))}; SPR = [0, 8, 15, 20, 30, 40, 50]
fig, ax = plt.subplots(1, 2, figsize=(12, 4.4))
for per, c in (('IS', '#08519c'), ('OOS', '#d62728')):
    ax[0].plot(SPR, [R[f'{per}_spr{x}']['net_usd'] for x in SPR], 'o-', color=c, label={'IS': 'Jun 2024 - Dec 2025', 'OOS': '2026'}[per])
    t = pd.read_pickle(f'{O}/trades/{per}_spr0.pkl').sort_values('close_ms'); ax[1].plot(pd.to_datetime(t.close_ms, unit='ms'), t.pnl.cumsum(), color=c)
ax[0].axhline(0, color='k', lw=.6); ax[0].set_xlabel('account spread at least (points; 0 = real Vantage)'); ax[0].set_ylabel('net $'); ax[0].legend(); ax[0].set_title('Net $ vs spread (fixed $100 per trade)')
ax[1].axhline(0, color='k', lw=.6); ax[1].set_title('Equity $, real Vantage spread (blue IS, red OOS)')
fig.tight_layout(); fig.savefig(f'{O}/spread.png', dpi=105); plt.close(fig)
cols = [('trades', 'Trades'), ('net_usd', 'Net $'), ('netR', 'Net R'), ('PF', 'PF'), ('win', 'Win %'), ('edge_pts', 'Edge/trade pts'), ('maxDD_usd', 'Max DD $'), ('slip_mean', 'Entry slip pts')]
def tab(per):
    h = f'<table><tr><th>Spread at least</th>' + ''.join(f'<th>{c}</th>' for _, c in cols) + '</tr>'
    for x in SPR:
        r = R[f'{per}_spr{x}']; h += f'<tr><td>{"real Vantage" if x == 0 else str(x) + " pts"}</td>'
        for k, _ in cols:
            v = r[k]; cl = ('pos' if v > (1.1 if k == 'PF' else 0) else 'neg') if k in ('net_usd', 'netR', 'PF', 'edge_pts') else ''
            h += f'<td class="{cl}">{f"{v:,}" if isinstance(v, (int, float)) else v}</td>'
        h += '</tr>'
    return h + '</table>'
i0, o0 = R['IS_spr0'], R['OOS_spr0']
s = f"""<h2>Your M15 LH design - spread stress, fixed $100 per trade (Vantage ticks)</h2>
<p class="small">Tick test only. Frozen design: M15 swings 50/50, max 2, orders live until replaced, SL 400 -> 200 after the fill, trailing 50/20, $6/lot. Every order risks $100 at 400 points (0.25 lot), no compounding.
<b>IS = 11 Jun 2024 - 31 Dec 2025, OOS = 2026</b> (user's split). Note: the design was SELECTED on Jan-Jun 2026, so 2026 is not unseen; Jun 2024 - Dec 2025 is the part it has never seen.
Spread stress: every tick's ask raised to at least bid + X points (real Vantage spread kept where it is already wider).</p>
<div class="verdict fail"><b>The fresh period is weak.</b> Jun 2024 - Dec 2025 with real spread: {i0['trades']} trades, <b>+${i0['net_usd']:,.0f}</b>, PF {i0['PF']}, only {i0['edge_pts']} points per trade, max DD ${i0['maxDD_usd']:,.0f}.
It breaks even at a ~30-point spread and loses above it. 2026: +${o0['net_usd']:,.0f}, PF {o0['PF']}, {o0['edge_pts']} points per trade, still +${R['OOS_spr50']['net_usd']:,.0f} at a 50-point spread.
The design works in a very volatile gold market (2026) and is close to flat in a normal one (2024-25).</div>
{img(f'{O}/spread.png')}<h4>IS - 11 Jun 2024 to 31 Dec 2025</h4>{tab('IS')}<h4>OOS - 2026</h4>{tab('OOS')}"""
open(f'{O}/section.html', 'w', encoding='utf-8').write(s); print('ok')
