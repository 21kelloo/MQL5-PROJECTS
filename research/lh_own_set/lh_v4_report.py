"""SPEC_v4_htf_rv.md page (ticks only) -> results_v4/section.html"""
import os, sys, json, numpy as np, pandas as pd
import matplotlib; matplotlib.use('Agg'); import matplotlib.pyplot as plt
H = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, f'{H}/../_common'); import rstats as S
from report import img, boots, table
O = f'{H}/results_v4'; A = {r['name']: r for r in json.load(open(f'{O}/stageA.json'))}; SEL = json.load(open(f'{O}/selected.json'))
BC = json.load(open(f'{O}/stageBC.json')) if os.path.exists(f'{O}/stageBC.json') else dict(B=[], C=[])
B = {r['name']: r for r in BC['B']}; C = {r['name']: r for r in BC['C']}
TFS = [15, 30, 60]; LOOKS = [25, 50, 75]; MAXP = [2, 4]; RVS = [None, 0.9, 1.0, 1.1, 1.25]; SQ = [400, 200, 150, 100, 60, 40]
an = lambda per, tf, lk, mp, rv: f'{per}_A_M{tf}_L{lk}_max{mp}_rv{rv}'
COLS = [('trades', 'Trades'), ('days_traded', 'Days'), ('ret_pct', 'Return %'), ('maxDD_eq_pct', 'Max DD %'), ('netR', 'Net R'), ('PF', 'PF'), ('win', 'Win %'),
        ('edge_pts', 'Edge/trade pts'), ('netR_cost10', 'Net R +10pts'), ('netR_cost20', 'Net R +20pts'), ('slip_mean', 'Entry slip pts')]
def cl(k, v):
    if k not in ('ret_pct', 'netR', 'PF', 'edge_pts', 'netR_cost10', 'netR_cost20') or v is None: return ''
    return 'pos' if v > (1.1 if k == 'PF' else (30 if k == 'edge_pts' else 0)) else 'neg'
def rows(items, title):
    h = f'<h4>{title}</h4><table><tr><th>Run</th>' + ''.join(f'<th>{c}</th>' for _, c in COLS) + '</tr>'
    for lab, r in items:
        if r is None: h += f'<tr><td>{lab}</td><td colspan="{len(COLS)}"><i>not run</i></td></tr>'; continue
        h += f'<tr><td>{lab}</td>' + ''.join(f'<td class="{cl(k, r.get(k))}">{"" if r.get(k) is None else (f"{r[k]:,}" if isinstance(r[k], (int, float)) else r[k])}</td>' for k, _ in COLS) + '</tr>'
    return h + '</table>'
def grid(per, key, fmt):
    h = f'<table><tr><th>{per}: TF / swing / max open</th>' + ''.join(f'<th>RV {"off" if rv is None else "&ge; " + str(rv)}</th>' for rv in RVS) + '</tr>'
    for tf in TFS:
        for lk in LOOKS:
            for mp in MAXP:
                h += f'<tr><td>M{tf} / {lk} bars / max {mp}</td>'
                for rv in RVS:
                    r = A[an(per, tf, lk, mp, rv)]; v = r[key]; sel = SEL.get('A') == an('TRAIN', tf, lk, mp, rv)
                    h += f'<td class="{cl(key, v)}"{" style=outline:3px solid #d62728" if sel else ""}>{fmt(v, r)}</td>'
                h += '</tr>'
    return h + '</table>'
f_ret = lambda v, r: f'{v:,.0f}% <span class=small>({r["trades"]})</span>'
f_pf = lambda v, r: '' if v is None else f'{v}'
f_edge = lambda v, r: '' if v is None else f'{v}'
tref, sref = A['TRAIN_ref'], A['TEST_ref']
if SEL.get('A'):
    base = SEL['base']; sq = SEL['squeeze']; wA_tr, wA_te = A[SEL['A']], A[SEL['A'].replace('TRAIN', 'TEST')]
    fin_tr = B.get(f'TRAIN_B_sq{sq}') if sq != 400 else wA_tr; fin_te = B.get(f'TEST_B_sq{sq}') if sq != 400 else wA_te
    lat = C.get('TEST_final_lat500'); dk = C.get('DUKA_final')
    def bt(name, a, b):
        t = pd.read_pickle(f'{O}/trades/{name}.pkl'); s = S.summary(t, risk=0.05)
        s['boot'] = S.boot(t, pd.date_range(a, pd.Timestamp(b) - pd.Timedelta(days=1), freq='B')); return s
    fname = f'TEST_B_sq{sq}' if sq != 400 else SEL['A'].replace('TRAIN', 'TEST')
    ST = {'Reference TEST (old M1 set)': bt('TEST_ref', '2026-07-01', '2026-12-09'), 'Stage-A winner TEST': bt(SEL['A'].replace('TRAIN', 'TEST'), '2026-07-01', '2026-12-09'),
          'Final TEST': bt(fname, '2026-07-01', '2026-12-09')}
    med = ST['Final TEST']['boot']['day_boot_R']['p50']
    WIN = (fin_te['ret_pct'] > sref['ret_pct'] and (fin_te['PF'] or 0) > max(1.1, sref['PF'] or 0) and (fin_te['edge_pts'] or 0) >= 30 and fin_te['netR_cost20'] > 0
           and med > 0 and lat and lat['ret_pct'] > 0 and dk and (dk['PF'] or 0) > 1.0)
    desc = f"M{base['tf']}, swing {base['lk']} bars, max {base['mp']} open, RV {'off' if base['rv'] is None else '&ge; ' + str(base['rv'])}, SL squeeze {'none' if sq == 400 else 'to ' + str(sq)}"
    verdict = f"""<div class="verdict {'pass' if WIN else 'fail'}"><b>Verdict: the new design {'WINS' if WIN else 'DOES NOT WIN'}.</b> Chosen on TRAIN only: <b>{desc}</b>.
TEST (Jul-Dec 8): {fin_te['ret_pct']:,}%, PF {fin_te['PF']}, {fin_te['trades']} trades, edge {fin_te['edge_pts']} pts/trade, net R after +20 pts {fin_te['netR_cost20']},
median day-bootstrap {med}R; at 500 ms {lat['ret_pct'] if lat else 'n/a'}%; on Dukascopy ticks 2026 PF {dk['PF'] if dk else 'n/a'}.
Your old M1 set on the same TEST: {sref['ret_pct']:,}%, PF {sref['PF']}, edge {sref['edge_pts']} pts.</div>"""
    sqrows = [(f'TRAIN SL->{q}', B.get(f'TRAIN_B_sq{q}')) for q in SQ] + [(f'TEST SL->{q}', B.get(f'TEST_B_sq{q}')) for q in SQ]
    extra = rows(sqrows, 'Stage B - SL squeeze on the Stage-A winner (SL 400 = no squeeze)') + rows(
        [('Final, TRAIN, 500 ms latency', C.get('TRAIN_final_lat500')), ('Final, TEST, 500 ms latency', C.get('TEST_final_lat500')),
         ('Final, Jan-Dec continuous', C.get('FULL_final')), ('Final on Dukascopy ticks 2026', dk), ('Old M1 set on Dukascopy ticks 2026', C.get('DUKA_ref'))], 'Stress and confirmation') + \
        '<h3>Statistics in R (chat-Claude style)</h3>' + table(ST, 'TEST window, $ at 5% risk') + boots(ST, 'Bootstraps (10,000 paths)')
    fig, ax = plt.subplots(1, 2, figsize=(12, 4.5))
    for a, per in zip(ax, ('TRAIN', 'TEST')):
        for nm, lb, c in ((f'{per}_ref', 'old M1 set', '#999'), (SEL['A'].replace('TRAIN', per), 'Stage-A winner', '#08519c'), (f'{per}_B_sq{sq}' if sq != 400 else None, f'final (squeeze {sq})', '#d62728')):
            if nm and os.path.exists(f'{O}/trades/{nm}_eq.pkl'): e = pd.read_pickle(f'{O}/trades/{nm}_eq.pkl'); a.plot(e.index, e.values, label=lb, color=c)
        a.set_yscale('log'); a.legend(fontsize=8); a.set_title(f'{per}: fresh $10,000, 5% risk (log)')
    fig.tight_layout(); fig.savefig(f'{O}/equity.png', dpi=105); plt.close(fig); extra = img(f'{O}/equity.png') + extra
else:
    verdict = '<div class="verdict fail"><b>Verdict: no combination qualified on TRAIN (PF &gt; 1.1 and &ge; 50 trades) - the new design does not win.</b></div>'; extra = ''
s = f"""<h2>Liquidity Hunter - higher-timeframe swings + relative-volatility switch (Vantage ticks 2026) - SPEC_v4_htf_rv.md</h2>
<p class="small">Tick test only. Written before any run. Swings on M15/M30/H1 with 25/50/75 bars each side (strict highest high / lowest low), max 2 or 4 open,
pending orders live until filled or replaced by a newer swing (amendment 1), RV switch = 5-day / 63-day average daily range &ge; k. SL 400, trailing 50/20, 5% risk, $6/lot.
<b>TRAIN Jan 1 - Jun 30, TEST Jul 1 - Dec 8.</b> Reference = your old M1 set.</p>{verdict}{extra}
{rows([('Old M1 set TRAIN', tref), ('Old M1 set TEST', sref)], 'Reference')}
<h3>Stage A - all 90 combinations (return %, trades in brackets; red box = TRAIN-selected)</h3><h4>TRAIN</h4>{grid('TRAIN', 'ret_pct', f_ret)}<h4>TEST</h4>{grid('TEST', 'ret_pct', f_ret)}
<h4>TEST - edge per trade (points; green = at least 30)</h4>{grid('TEST', 'edge_pts', f_edge)}<h4>TEST - profit factor</h4>{grid('TEST', 'PF', f_pf)}"""
open(f'{O}/section.html', 'w', encoding='utf-8').write(s); print('ok')
