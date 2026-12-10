"""Equity curves for the reel-card tests (cumulative result per trade, by close date)."""
import pandas as pd, matplotlib; matplotlib.use('Agg'); import matplotlib.pyplot as plt
import ibs_grid as G
R = 'results'
def plot(series, title, ylab, out):
    fig, ax = plt.subplots(figsize=(11, 4.3))
    for lab, (d, v, c, lw) in series.items(): ax.plot(pd.to_datetime(d), v.cumsum(), label=lab, color=c, lw=lw)
    ax.axhline(0, color='k', lw=.6); ax.set_title(title); ax.set_ylabel(ylab); ax.grid(alpha=.3); ax.legend(fontsize=8, loc='upper left')
    fig.tight_layout(); fig.savefig(out, dpi=100); plt.close(fig)
# Turnaround Tuesday
S = {}
for f, lab, c, lw in (('A_card_below_SMA40', 'A card: Monday below SMA40', '#d62728', 2), ('B_classic_Monday_down', 'B classic: Monday down', '#7f7f7f', 1.2), ('C_both', 'C both', '#1f77b4', 1.2)):
    t = pd.read_csv(f'{R}/TT_{f}.csv'); S[lab] = (t.date, t.pts, c, lw)
plot(S, 'Turnaround Tuesday GER40 2016-2026 - cumulative index points (1 contract, after costs)', 'points', f'{R}/eq_tt.png')
# IBS
RUNS = [('Card (exit 0.50, no filter, no stop, long)', ('CARD', False, None, 'long'), '#ff7f0e', 1.5),
        ('YOUR LIVE SET (exit 0.70, SMA200, 2xATR stop, long+short)', ('SAPSAN', True, 2, 'both'), '#000000', 2.2),
        ('Your set, long only', ('SAPSAN', True, 2, 'long'), '#1f77b4', 1.5),
        ('Shorts only (your rules)', ('SAPSAN', True, 2, 'short'), '#9467bd', 1.2),
        ('Shorts only, no filter, no stop', ('SAPSAN', False, None, 'short'), '#8c564b', 1),
        ('Winner: SAPSAN exit, no filter, no stop, long', ('SAPSAN', False, None, 'long'), '#d62728', 2),
        ('Winner + 4xATR crash stop', ('SAPSAN', False, 4, 'long'), '#2ca02c', 1.5)]
for sym in ('US100', 'US500'):
    d, D = G.prep(sym); S = {}
    for lab, a, c, lw in RUNS: t = G.run(d, D, *a); S[lab] = (t.date, t.R, c, lw)
    plot(S, f'IBS {sym} 2016-2026 - cumulative R (1R = 20-day average daily range)', 'R', f'{R}/eq_ibs_{sym}.png'); print(sym, flush=True)
# ATR Candle
S = {}
for f, c, lw in (('ATR200', '#d62728', 2), ('ATR50', '#7f7f7f', 1.2), ('ATR14', '#1f77b4', 1.2)):
    t = pd.read_csv(f'{R}/AC_{f}.csv'); S[f'{f}' + (' (SAPSAN = card)' if f == 'ATR200' else '')] = (t.date, t.R, c, lw)
plot(S, 'ATR Candle XAUUSD H1 2016-2026 - cumulative R (1R = 0.5% stop)', 'R', f'{R}/eq_ac.png'); print('done')
