"""LH tick test page (SPEC_v2_ticks.md) -> results_tick/section.html. Separate page from the M1-candle test; never mixed."""
import os, sys, json, re, numpy as np, pandas as pd
import matplotlib; matplotlib.use('Agg'); import matplotlib.pyplot as plt
H = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, f'{H}/../_common'); import rstats as S
from report import table, boots, img
O = f'{H}/results_tick'; G = {r['name']: r for r in json.load(open(f'{O}/grid.json'))}
X = {}
for f in ('stress.json', 'posthoc.json', 'duka.json'):
    if os.path.exists(f'{O}/{f}'): X.update({r['name']: r for r in json.load(open(f'{O}/{f}'))})
TR = lambda n: pd.read_pickle(f'{O}/trades/{n}.pkl')
OFFS = [0, 0.005, 0.01, 0.02, 0.05, 0.10, 0.14]; SQS = [400, 200, 150, 100, 60, 40]
IS, OOS = ('2026-01-01', '2026-04-01'), ('2026-04-01', '2026-12-09')
bd = lambda a, b: pd.date_range(a, pd.Timestamp(b) - pd.Timedelta(days=1), freq='B')
name = lambda per, o, q: f'{per}_off{o}_sq{q}'
# ---- selection on IS (fixed rule): highest IS return with PF > 1.1 and >= 100 trades
cand = [(G[name('IS', o, q)]['ret_pct'], o, q) for o in OFFS for q in SQS if (G[name('IS', o, q)]['PF'] or 0) > 1.1 and G[name('IS', o, q)]['trades'] >= 100]
_, so, sq = max(cand); SEL = (so, sq)
bIS, bOOS, sIS, sOOS = G[name('IS', 0, 400)], G[name('OOS', 0, 400)], G[name('IS', so, sq)], G[name('OOS', so, sq)]
# ---- R summaries + bootstraps
def blk(n, a, b, bt=True):
    t = TR(n); s = S.summary(t, risk=0.05)
    if bt: s['boot'] = S.boot(t, bd(a, b))
    return s
ST = {'Baseline IS (Jan-Mar)': blk(name('IS', 0, 400), *IS), 'Baseline OOS (Apr-Dec 8)': blk(name('OOS', 0, 400), *OOS),
      f'Selected IS (off {so}%, SL->{sq})': blk(name('IS', so, sq), *IS), f'Selected OOS (off {so}%, SL->{sq})': blk(name('OOS', so, sq), *OOS)}
bmed = ST['Baseline OOS (Apr-Dec 8)']['boot']['day_boot_R']['p50']; smed = ST[f'Selected OOS (off {so}%, SL->{sq})']['boot']['day_boot_R']['p50']
BASE_OK = bOOS['ret_pct'] > 0 and (bOOS['PF'] or 0) > 1.1 and bmed > 0
lat = X.get(f'OOS_off{float(so)}_sq{sq}_lat500')
NEW_OK = sOOS['ret_pct'] > 0 and (sOOS['PF'] or 0) > 1.1 and sOOS['ret_pct'] > bOOS['ret_pct'] and smed > 0 and (lat is not None and lat['ret_pct'] > 0)
if (so, sq) == (0, 400): NEW_OK = False
# ---- monthly diagnosis (continuous Jan->Dec baseline on ticks) vs M1 candles
full = TR('base_FULL'); full['m'] = pd.to_datetime(full.close_ms, unit='ms').dt.to_period('M')
full['pts'] = (full.close - full.open) * full.dir / 0.01
spread = {}
for ln in open('D:/duka_cache/vantage_export.log', encoding='utf-8'):
    mm = re.match(r'(\d{4}-\d{2}):.*spread median (\d+) p95 (\d+)', ln)
    if mm: spread[mm.group(1)] = (int(mm.group(2)), int(mm.group(3)))
c26 = pd.read_csv(f'{H}/results/trades_main_2026-now.csv', parse_dates=['date']); c26['m'] = c26.date.dt.to_period('M')
cm = c26.groupby('m').R.sum()
mon = []
for m, g in full.groupby('m'):
    w, l = g[g.R > 0], g[g.R <= 0]
    mon.append(dict(month=str(m), trades=len(g), win=round(100 * len(w) / len(g), 1), netR=round(g.R.sum(), 1), PF=round(w.R.sum() / -l.R.sum(), 2) if len(l) and l.R.sum() else None,
                    avg_win_pts=round(w.pts.mean(), 1) if len(w) else None, avg_loss_pts=round(l.pts.mean(), 1) if len(l) else None,
                    full_SL=int((g.why == 'SL').sum()), entry_slip=round(g.entry_slip_pts.mean(), 1), slip_p95=round(np.percentile(g.entry_slip_pts, 95), 0),
                    spread_med=spread.get(str(m), ('', ''))[0], spread_p95=spread.get(str(m), ('', ''))[1], candle_R=round(float(cm.get(m, np.nan)), 1)))
MON = pd.DataFrame(mon)
# ---- charts
fig, ax = plt.subplots(3, 1, figsize=(11, 13))
x = full.sort_values('close_ms'); ax[0].plot(pd.to_datetime(x.close_ms, unit='ms'), x.R.cumsum(), color='#08519c', label='Vantage ticks (real raw bid/ask)')
y = c26.sort_values('close_t'); ax[0].plot(pd.to_datetime(y.close_t, unit='s'), y.R.cumsum(), color='#999', ls='--', label='M1 candles (old test, for reference only)')
ax[0].axvline(pd.Timestamp('2026-04-01'), color='r', lw=1); ax[0].text(pd.Timestamp('2026-04-03'), ax[0].get_ylim()[1] * .9, 'OOS starts', color='r')
ax[0].axhline(0, color='k', lw=.6); ax[0].legend(); ax[0].set_title('Baseline (your settings), 2026 - cumulative R (1R = 400-point stop)')
for (per, rng_), a in zip((('IS', IS), ('OOS', OOS)), ax[1:]):
    for o, q, lab, c in ((0, 400, 'baseline', '#08519c'), (0.14, 400, 'idea 1: early entry 0.14%', '#e6550d'), (0, 40, 'idea 2: SL->40 squeeze', '#31a354'), (so, sq, f'IS-selected (off {so}%, SL->{sq})', '#d62728')):
        n = name(per, o, q)
        if os.path.exists(f'{O}/trades/{n}_eq.pkl'):
            e = pd.read_pickle(f'{O}/trades/{n}_eq.pkl'); a.plot(e.index, e.values, label=lab, color=c)
    a.set_yscale('log'); a.legend(fontsize=8); a.set_title(f'{per} {rng_[0]} -> {rng_[1]}: fresh $10,000, 5% risk (log scale)')
fig.tight_layout(); fig.savefig(f'{O}/equity.png', dpi=105); plt.close(fig)


def grid_html(per, key, fmt):
    h = f'<table><tr><th>{per}: early entry \\ SL after fill</th>' + ''.join(f'<th>SL {q}</th>' for q in SQS) + '</tr>'
    for o in OFFS:
        h += f'<tr><td>offset {o}%</td>'
        for q in SQS:
            r = G[name(per, o, q)]; v = r[key]; mark = ' style="outline:3px solid #d62728"' if (o, q) == SEL else (' style="outline:2px solid #222"' if (o, q) == (0, 400) else '')
            c = 'pos' if (key == 'PF' and (v or 0) > 1.1) or (key != 'PF' and (v or 0) > 0) else 'neg'
            h += f'<td class="{c}"{mark}>{fmt(v)}</td>'
        h += '</tr>'
    return h + '</table>'


def rowtab(rows, title):
    cols = ['trades', 'ret_pct', 'maxDD_eq_pct', 'netR', 'PF', 'win', 'slip_mean', 'slip_p95', 'exits']
    hd = ['Trades', 'Return % (5% risk)', 'Max DD % (equity)', 'Net R', 'PF (R)', 'Win %', 'Entry slip mean pts', 'Entry slip p95', 'Exits']
    h = f'<h4>{title}</h4><table><tr><th>Run</th>' + ''.join(f'<th>{c}</th>' for c in hd) + '</tr>'
    for lab, r in rows:
        if r is None: h += f'<tr><td>{lab}</td><td colspan="9"><i>not run</i></td></tr>'; continue
        h += f'<tr><td>{lab}</td>' + ''.join(f'<td class="{("pos" if (r[c] or 0) > (1.1 if c == "PF" else 0) else "neg") if c in ("ret_pct", "netR", "PF") else ""}">{(f"{r[c]:,}" if isinstance(r[c], (int, float)) else r[c]) if c != "exits" else ", ".join(f"{k} {v}" for k, v in r[c].items())}</td>' for c in cols) + '</tr>'
    return h + '</table>'


fmtp = lambda v: f'{v:,.0f}%'
oos_pos = sum(G[name('OOS', o, q)]['ret_pct'] > 0 for o in OFFS for q in SQS)
s = f"""<h2>Liquidity Hunter - your own set on REAL TICKS (Vantage raw, 2026)</h2>
<p class="small">This page is the tick test only (SPEC_v2_ticks.md, written 9 Dec 2026 before any tick result). The one-minute candle test is on the other page and is not mixed in here
(the grey dashed line in the first chart is drawn only so you can see where the two disagree).</p>
<p><b>Data:</b> your Vantage raw-spread account's own XAUUSD+ ticks (VantageMarkets-Live 4), exported read-only from your MT5: 2 Jan - 8 Dec 2026, ~166 million ticks, real bid AND real ask
(median spread 9-13 points). Clock checked against Dukascopy: Vantage time = New York + 7 h. <b>In-sample (IS) = Jan-Mar 2026, out-of-sample (OOS) = 1 Apr - 8 Dec 2026</b>, each from a fresh $10,000.
<br><b>Settings:</b> unchanged from your set - lookback 50/50 M1, stop orders at the swing, 03:00-21:00 server time, max 7, SL 400 / TP 10,000, trailing 50/20 on every tick, 5% risk, $6/lot.
Every fill and exit happens at the first real tick through the level, at that tick's price.</p>
<div class="verdict {'pass' if BASE_OK else 'fail'}"><b>Baseline (your settings): {'STILL WORKS' if BASE_OK else 'DOES NOT WORK out-of-sample'}.</b>
IS: {bIS['ret_pct']:,}% , PF {bIS['PF']}, {bIS['trades']} trades. OOS: <b>{bOOS['ret_pct']:,}%</b>, PF {bOOS['PF']}, {bOOS['trades']} trades, max DD {bOOS['maxDD_eq_pct']}%; median OOS day-bootstrap {bmed}R.</div>
<div class="verdict {'pass' if NEW_OK else 'fail'}"><b>New ideas: {'WIN' if NEW_OK else 'DO NOT WIN'}.</b> Chosen on IS only by the fixed rule: <b>early entry {so}% + SL squeezed to {sq}</b>
(IS {sIS['ret_pct']:,}%, PF {sIS['PF']}). OOS: <b>{sOOS['ret_pct']:,}%</b>, PF {sOOS['PF']}, max DD {sOOS['maxDD_eq_pct']}%; median OOS day-bootstrap {smed}R;
at 500 ms latency OOS {('%s%%' % format(lat['ret_pct'], ',')) if lat else 'not run'}. {oos_pos} of 42 combinations were positive OOS.</div>
<h3>Equity</h3>{img(f'{O}/equity.png')}
{rowtab([('Baseline IS', bIS), ('Baseline OOS', bOOS), ('Baseline Jan -> Dec continuous', G.get('base_FULL')), (f'Selected IS (off {so}%, SL {sq})', sIS), (f'Selected OOS (off {so}%, SL {sq})', sOOS)]
          + [(lab, X.get(k)) for lab, k in ((f'Selected IS, 500 ms latency', f'IS_off{float(so)}_sq{sq}_lat500'), ('Selected OOS, 500 ms latency', f'OOS_off{float(so)}_sq{sq}_lat500'),
                                            ('Selected IS, 2 s latency', f'IS_off{float(so)}_sq{sq}_lat2000'), ('Selected OOS, 2 s latency', f'OOS_off{float(so)}_sq{sq}_lat2000'),
                                            ('POST-HOC: baseline, session on GMT (as live EA)', 'post_FULL_gmt'), ('POST-HOC: baseline IS on Dukascopy ticks (cross-check)', 'post_IS_duka'), ('POST-HOC: baseline OOS on Dukascopy ticks', 'post_OOS_duka'), ('POST-HOC: baseline Jan-Dec on Dukascopy ticks', 'post_FULL_duka'))], 'Key runs (Vantage ticks unless stated)')}
<h3>Statistics in R (chat-Claude style)</h3>{table(ST, 'Baseline and IS-selected combination; $ columns at 5% risk compounding')}{boots(ST, 'Bootstraps and shuffles (10,000 paths)')}
<h3>Month by month - where the bleeding comes from (baseline, continuous run)</h3>
<table><tr><th>Month</th><th>Trades</th><th>Win %</th><th>Net R (ticks)</th><th>PF</th><th>Avg win pts</th><th>Avg loss pts</th><th>Full 400-pt stops</th><th>Entry slip mean pts</th><th>Entry slip p95</th>
<th>Vantage spread median</th><th>spread p95</th><th>Net R on M1 candles (old test)</th></tr>
{''.join(f"<tr><td>{r.month}</td><td>{r.trades}</td><td>{r.win}</td><td class='{'pos' if r.netR > 0 else 'neg'}'>{r.netR}</td><td>{r.PF}</td><td>{r.avg_win_pts}</td><td>{r.avg_loss_pts}</td><td>{r.full_SL}</td><td>{r.entry_slip}</td><td>{r.slip_p95:.0f}</td><td>{r.spread_med}</td><td>{r.spread_p95}</td><td>{r.candle_R}</td></tr>" for r in MON.itertuples())}</table>
<div class="note"><b>Why it "bled" from April - diagnosis (written after the results, POST-HOC):</b><ul>
<li><b>The edge shrank, it did not flip.</b> Win rate stayed ~86-88% and the 400-point losses stayed the same size, but the <b>average win fell from 110-150 points (Jan-Apr) to ~80-95 points (May-Dec)</b>
- gold moved less after each swing break, so the 50/20 trail caught smaller runs. Net R per month fell from +25..+37R to +5..+13R; December so far is negative.</li>
<li><b>The safety margin is now tiny.</b> Out-of-sample the baseline earns {round(bOOS["netR"]/bOOS["trades"]*400,0):.0f} points per trade on average (IS: {round(bIS["netR"]/bIS["trades"]*400,0):.0f}).
Live costs that this recorded-tick test cannot see - order latency, requotes, the stop order filling a few ticks later than the recorded tick, VPS lag on the trailing modify - only need to add
up to about that many points per trade to turn the live account flat or negative. In Jan-Mar the margin was large enough to absorb them; from April it was not.</li>
<li><b>Not the session clock.</b> Running the session on GMT (as the live EA does) still gives {X["post_FULL_gmt"]["ret_pct"]:,}% for Jan-Dec (PF {X["post_FULL_gmt"]["PF"]}) - not the cause.</li>
<li><b>Warning - the result depends on the feed.</b> On Dukascopy's ticks the SAME settings for the SAME Jan-Mar lose <b>{X["post_IS_duka"]["ret_pct"]}%</b> (PF {X["post_IS_duka"]["PF"]}, entry slip {X["post_IS_duka"]["slip_mean"]} pts)
while Vantage's ticks give +{X["post_IS_vt_sameperiod"]["ret_pct"]:,}%. A strategy whose sign changes between two clean gold feeds lives on tick micro-structure; that is exactly the kind of edge that execution eats.</li>
<li><b>Spread</b> rose from 9-10 to 13 points (Mar-Jul) and fell back to 11, but the worst months (May, Sep-Dec) are not the widest-spread months, so spread is a smaller factor than the smaller wins.</li></ul></div>
<h3>The 42 combinations (return %, fresh $10,000, 5% risk)</h3><p class="small">Row 0% = idea 2 alone; column SL 400 = idea 1 alone; black box = your baseline; red box = IS-selected.</p>
<h4>In-sample Jan-Mar</h4>{grid_html('IS', 'ret_pct', fmtp)}<h4>Out-of-sample Apr-Dec 8</h4>{grid_html('OOS', 'ret_pct', fmtp)}
<h4>Profit factor (R), out-of-sample</h4>{grid_html('OOS', 'PF', lambda v: v)}
<h4>Net R, out-of-sample</h4>{grid_html('OOS', 'netR', lambda v: f'{v:,.1f}')}
<h4>Max drawdown % (equity), out-of-sample</h4>{grid_html('OOS', 'maxDD_eq_pct', lambda v: f'{v}%')}"""
open(f'{O}/section.html', 'w', encoding='utf-8').write(s)
MON.to_csv(f'{O}/monthly.csv', index=False)
json.dump(dict(selected=SEL, BASE_OK=BASE_OK, NEW_OK=NEW_OK, bOOS=bOOS, sOOS=sOOS, bmed=bmed, smed=smed, oos_pos=int(oos_pos)), open(f'{O}/verdict.json', 'w'), indent=1, default=str)
print('selected', SEL, 'BASE_OK', BASE_OK, 'NEW_OK', NEW_OK); print(MON.to_string())
