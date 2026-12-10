import os, sys, json, numpy as np, pandas as pd
import matplotlib; matplotlib.use('Agg'); import matplotlib.pyplot as plt
H = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, f'{H}/../_common'); from report import img
O = f'{H}/results'
def pf(r): g, l = r[r > 0].sum(), -r[r < 0].sum(); return round(g / l, 2) if l else 99.0
def mdd(c): c = np.r_[0, np.cumsum(c)]; return round(float((np.maximum.accumulate(c) - c).max()), 2)
S = {}
for src in ('vantage', 'duka'):
    x = pd.read_csv(f'{O}/trades_{src}_SOLO.csv.gz', parse_dates=['open', 'close']); p = pd.read_csv(f'{O}/trades_{src}_SAPSAN.csv.gz', parse_dates=['open', 'close'])
    rows = []
    for s, g in x.groupby('strat'):
        r = g.R.values
        rows.append(dict(strat=s, trades=len(g), win=round(100 * (r > 0).mean(), 1), PF=pf(r), avgR=round(r.mean(), 3), netR=round(r.sum(), 1), maxDD_R=mdd(r),
                         slip=round(g.slip_pts.mean(), 1), exits=', '.join(f'{k} {v}' for k, v in g.why.value_counts().items()), PASS=bool(pf(r) >= 1.10 and r.sum() > 0)))
    T = pd.DataFrame(rows)
    mon = x.assign(m=x.close.dt.to_period('M')).pivot_table(index='strat', columns='m', values='R', aggfunc='sum').round(1)
    d = p.assign(day=p.close.dt.normalize()).groupby('day').pct.sum()
    eq = p.sort_values('close').pct.cumsum(); dd = (np.maximum.accumulate(np.r_[0, eq.values]) - np.r_[0, eq.values]).max()
    pm = p.assign(m=p.close.dt.to_period('M')).groupby('m').pct.sum().round(2)
    port = dict(total_pct=round(p.pct.sum(), 2), maxDD_pct=round(float(dd), 2), worst_day_pct=round(float(d.min()), 2), months_pos=int((pm > 0).sum()), months=len(pm), trades=len(p))
    S[src] = dict(T=T, mon=mon, port=port, pm=pm, eq=p.sort_values('close').set_index('close').pct.cumsum())
fig, ax = plt.subplots(1, 2, figsize=(13, 4.6))
for src, c in (('vantage', '#08519c'), ('duka', '#d62728')): ax[0].plot(S[src]['eq'].index, S[src]['eq'].values, color=c, label=f'{src} ticks')
ax[0].axhline(0, color='k', lw=.6); ax[0].legend(); ax[0].set_title('SAPSAN LH (all nine, default risk 2.5 %, cap 6.25 %) - % of start, not compounded')
x = pd.read_csv(f'{O}/trades_vantage_SOLO.csv.gz', parse_dates=['close'])
for s, g in x.groupby('strat'): g = g.sort_values('close'); ax[1].plot(g.close, g.R.cumsum(), label=s)
ax[1].axhline(0, color='k', lw=.6); ax[1].legend(fontsize=7, ncol=3); ax[1].set_title('Each strategy alone, Vantage ticks - cumulative R')
fig.tight_layout(); fig.savefig(f'{O}/equity.png', dpi=105); plt.close(fig)
V, D = S['vantage'], S['duka']; BLOCK = V['port']['total_pct'] > 0 and V['port']['maxDD_pct'] < 10 and D['port']['total_pct'] > 0
def tab(T):
    h = '<table><tr>' + ''.join(f'<th>{c}</th>' for c in ['Strategy', 'Trades', 'Win %', 'PF', 'Avg R', 'Net R', 'Max DD (R)', 'Entry slip pts', 'Exits', 'Pass']) + '</tr>'
    for r in T.itertuples():
        h += f"<tr><td>{r.strat}</td><td>{r.trades}</td><td>{r.win}</td><td class='{'pos' if r.PF >= 1.1 else 'neg'}'>{r.PF}</td><td>{r.avgR}</td><td class='{'pos' if r.netR > 0 else 'neg'}'>{r.netR}</td><td>{r.maxDD_R}</td><td>{r.slip}</td><td>{r.exits}</td><td class='{'pos' if r.PASS else 'neg'}'>{'PASS' if r.PASS else 'fail'}</td></tr>"
    return h + '</table>'
def mtab(m):
    h = '<table><tr><th>R by month</th>' + ''.join(f'<th>{c}</th>' for c in m.columns.astype(str)) + '</tr>'
    for s, r in m.iterrows(): h += f'<tr><td>{s}</td>' + ''.join(f"<td class='{'pos' if v > 0 else ('neg' if v < 0 else '')}'>{'' if pd.isna(v) else v}</td>" for v in r.values) + '</tr>'
    return h + '</table>'
pmt = lambda pm: '<table><tr>' + ''.join(f'<th>{k}</th>' for k in pm.index.astype(str)) + '</tr><tr>' + ''.join(f"<td class='{'pos' if v > 0 else 'neg'}'>{v}%</td>" for v in pm.values) + '</tr></table>'
npass = int(V['T'].PASS.sum())
s = f"""<h2>SAPSAN's Liquidity Hunter - all nine strategies (S1-S9) on real ticks 2026</h2>
<p class="small">Tick test only (SPEC: research/sapsan_lh_ticks/SPEC.md, written before any run). Presets read from SapSan1.03 - identical to the Gold X9 research presets.
Engine = the tested goldx9 port with every fill, stop and target on real ticks at the tick's price. Vantage raw XAUUSD+ ticks 2 Jan - 8 Dec 2026 (main), Dukascopy ticks (feed check).
Costs: real spread, $6/lot commission, swap 0.008%/night. Warm-up swing history before 2026 from Dukascopy candles.</p>
<div class="verdict {'pass' if BLOCK else 'fail'}"><b>SAPSAN LH block: {'PASSES' if BLOCK else 'DOES NOT PASS'}.</b> At SAPSAN default risk (all nine = 2.5 %, cap 6.25 %):
Vantage ticks <b>{V['port']['total_pct']:+}%</b> for 2026, max DD {V['port']['maxDD_pct']}%, worst day {V['port']['worst_day_pct']}%, {V['port']['months_pos']}/{V['port']['months']} months positive, {V['port']['trades']} trades;
Dukascopy ticks <b>{D['port']['total_pct']:+}%</b>, max DD {D['port']['maxDD_pct']}%. {npass} of 9 strategies pass alone (PF &ge; 1.10 and net R &gt; 0) on Vantage ticks.</div>
{img(f'{O}/equity.png')}
<h3>Each strategy alone - Vantage ticks (1R = the strategy's stop)</h3>{tab(V['T'])}{mtab(V['mon'])}
<h4>Portfolio % by month (SAPSAN default risk) - Vantage</h4>{pmt(V['pm'])}
<h3>Feed check - Dukascopy ticks</h3>{tab(D['T'])}<h4>Portfolio % by month - Dukascopy</h4>{pmt(D['pm'])}
<div class="note">The open-risk cap (6.25 %) never removed an order in 2026: the capped and uncapped runs have identical trades. Results are % of the starting balance, not compounded, ignoring lot rounding (an account large enough that every strategy's share is above 0.01 lot - with $10k at 2.5 % split nine ways, several shares are below the minimum lot and SAPSAN would skip them).</div>"""
open(f'{O}/section.html', 'w', encoding='utf-8').write(s)
print('BLOCK', BLOCK, V['port'], D['port']); print(V['T'][['strat', 'trades', 'win', 'PF', 'netR', 'maxDD_R', 'slip', 'PASS']].to_string()); print(D['T'][['strat', 'trades', 'PF', 'netR', 'PASS']].to_string()); print(V['pm'].to_dict())
