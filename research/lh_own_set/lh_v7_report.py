import os, sys, json, numpy as np, pandas as pd
import matplotlib; matplotlib.use('Agg'); import matplotlib.pyplot as plt
H = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, f'{H}/../_common'); from report import img
O = f'{H}/results_v7'; A = {r['name']: r for r in json.load(open(f'{O}/stageA.json'))}; BC = json.load(open(f'{O}/stageBC.json')); S = json.load(open(f'{O}/selected.json'))
B = {r['name']: r for r in BC['B']}; C = {r['name']: r for r in BC['C']}
TFS = [15, 30, 60]; LOOKS = [25, 50, 75]; MAXP = [2, 4]; RVS = [None, 0.9, 1.0, 1.1, 1.25]
w = S['A']; wo = w.replace('IS_', 'OOS_', 1); iw, ow = A[w], A[wo]
rng = np.random.default_rng(3); R = pd.read_pickle(f'{O}/trades/{wo}.pkl').R.values; pboot = (rng.choice(R, (20000, len(R))).sum(1) <= 0).mean()
OK = ow['net_usd'] > 0 and ow['PF'] > 1.3 and ow['edge_pts'] >= 40 and ow['net_cost20_usd'] > 0 and pboot < 0.05 and C['OOS_C_spr20']['net_usd'] > 0
fig, ax = plt.subplots(figsize=(11, 4.2))
for nm, lab, c in ((w, 'IS Jun 2024 - Dec 2025', '#08519c'), (wo, 'OOS 2026', '#d62728')):
    t = pd.read_pickle(f'{O}/trades/{nm}.pkl').sort_values('close_ms'); ax.plot(pd.to_datetime(t.close_ms, unit='ms'), t.pnl.cumsum(), color=c, label=lab)
ax.axhline(0, color='k', lw=.6); ax.legend(); ax.set_title('Selected design, fixed $100 per trade - cumulative $'); fig.tight_layout(); fig.savefig(f'{O}/equity.png', dpi=105); plt.close(fig)
cols = [('trades', 'Trades'), ('net_usd', 'Net $'), ('PF', 'PF'), ('win', 'Win %'), ('edge_pts', 'Edge pts'), ('net_cost20_usd', 'Net $ +20pts cost'), ('maxDD_usd', 'Max DD $')]
def rows(items, title):
    h = f'<h4>{title}</h4><table><tr><th>Run</th>' + ''.join(f'<th>{c}</th>' for _, c in cols) + '</tr>'
    for lab, r in items:
        h += f'<tr><td>{lab}</td>' + ''.join(f"<td class='{('pos' if (r[k] or 0) > (1.1 if k == 'PF' else 0) else 'neg') if k in ('net_usd', 'PF', 'edge_pts', 'net_cost20_usd') else ''}'>{r[k]:,}</td>" if isinstance(r[k], (int, float)) else f'<td>{r[k]}</td>' for k, _ in cols) + '</tr>'
    return h + '</table>'
def grid(per):
    h = f'<table><tr><th>{per}: TF / swing / max</th>' + ''.join(f'<th>RV {"off" if rv is None else "&ge; " + str(rv)}</th>' for rv in RVS) + '</tr>'
    for tf in TFS:
        for lk in LOOKS:
            for mp in MAXP:
                h += f'<tr><td>M{tf} / {lk} / max {mp}</td>'
                for rv in RVS:
                    n = f'{per}_A_M{tf}_L{lk}_max{mp}_rv{rv}'; r = A[n]; sel = n in (w, wo)
                    h += f"<td class='{'pos' if r['net_usd'] > 0 else 'neg'}'{' style=outline:3px solid #d62728' if sel else ''}>${r['net_usd']:,.0f} <span class=small>({r['trades']}, PF {r['PF']})</span></td>"
                h += '</tr>'
    return h + '</table>'
desc = f"M{S['base']['tf']} swings, {S['base']['lk']} bars each side, max {S['base']['mp']} open, RV switch &ge; {S['base']['rv']}, no SL squeeze"
s = f"""<h2>Your LH design re-selected on 2024-25, tested on untouched 2026 (Vantage ticks, fixed $100) - SPEC_v7_htf_2024.md</h2>
<p class="small">Tick test only. Selection used ONLY 11 Jun 2024 - 31 Dec 2025; 2026 was never looked at. 90 combinations (M15/M30/H1 x 25/50/75 x max 2/4 x RV), then SL squeeze, then spread floors.
Every order risks $100 at 400 points (0.25 lot), no compounding. RV = ADR5/ADR63 (Dukascopy daily ranges).</p>
<div class="verdict {'pass' if OK else 'fail'}"><b>Verdict: design {'CONFIRMED' if OK else 'NOT confirmed'}.</b> Selected on 2024-25: <b>{desc}</b>.
IS: {iw['trades']} trades, +${iw['net_usd']:,.0f}, PF {iw['PF']}, {iw['edge_pts']} pts/trade, max DD ${iw['maxDD_usd']:,.0f}.
<b>OOS 2026: {ow['trades']} trades, +${ow['net_usd']:,.0f}, PF {ow['PF']}, {ow['edge_pts']} pts/trade, max DD ${ow['maxDD_usd']:,.0f}</b>; +${ow['net_cost20_usd']:,.0f} after +20 pts/trade;
bootstrap chance of luck {pboot:.4f}; +${C['OOS_C_spr20']['net_usd']:,.0f} at a 20-pt spread floor. All 90 combinations were positive on IS and on OOS.</div>
<div class="note">The SL squeeze (idea 2) LOWERED the 2024-25 result for this design (every squeeze level below 400), so it was not selected. Max 2 vs 4 gives identical trades (the cap never binds).
M30/25 and M15/50 are the same swing window (12.5 h each side) and give nearly identical trades. Limits: 61 OOS trades and 2.5 years of Vantage ticks; Vantage keeps no older ticks.</div>
{img(f'{O}/equity.png')}
{rows([('IS 2024-25', iw), ('OOS 2026', ow)], 'Selected design')}
{rows([(r['name'], r) for r in sorted(BC['B'], key=lambda r: r['name'])], 'Stage B - SL squeeze (400 = none)')}
{rows([(r['name'], r) for r in sorted(BC['C'], key=lambda r: (r['name'][:3], r.get('min_spread', 0)))], 'Stage C - spread floor (account spread at least X points)')}
<h3>All 90 combinations - net $ (trades, PF)</h3><h4>IS Jun 2024 - Dec 2025</h4>{grid('IS')}<h4>OOS 2026</h4>{grid('OOS')}"""
open(f'{O}/section.html', 'w', encoding='utf-8').write(s); print('OK', OK, 'pboot', pboot)
