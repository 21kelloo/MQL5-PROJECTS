"""Derived tables for the trend study, computed from the raw outputs of run_baseline.py / run_grid.py.
walkforward_summary.csv : per strategy/market/timeframe, all walk-forward test trades pooled
grid_robustness.csv     : share of parameter sets with avgR > 0 per period, median avgR
gross_vs_net.csv        : baseline trades before and after costs
market_character.csv    : daily ATR %, variance ratios, lag-1 autocorrelation, share of choppiness < 50
Usage: [FX_SRC=duka] python3 summarize.py SUFFIX   (SUFFIX = '' or e.g. '_AUDUSD_NZDUSD_GBPJPY')"""
import os, sys, glob, numpy as np, pandas as pd
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import engine as E
RES = '/home/claude/fxresearch/results' + ('_duka' if E.SRC == 'duka' else '')


def pf(r):
    l = -r[r <= 0].sum(); return round(r[r > 0].sum() / l, 2) if l > 0 else np.inf


def dd(r):
    eq = np.cumsum(r); return round(float((np.maximum.accumulate(np.r_[0, eq])[1:] - eq).max()), 1)


def walkforward(suf):
    w = pd.read_csv(f'{RES}/walkforward_trades{suf}.csv', parse_dates=['entry_t', 'exit_t']).sort_values('entry_t')
    rows = []
    for (s, m, tf), g in w.groupby(['strat', 'sym', 'tf']):
        r = g.R.values
        rows.append(dict(strat=s, sym=m, tf=tf, n=len(r), pf=pf(r), avgR=round(r.mean(), 3), netR=round(r.sum(), 1),
                         ddR=dd(r), first=int(g.year.min())))
    return pd.DataFrame(rows)


def robustness(suf):
    g = pd.read_csv(f'{RES}/grid_metrics{suf}.csv')
    per = [p for p in ('train', 'valid', 'oos', 'fresh') if p in set(g.period)]
    rows = []
    for (s, m, tf), x in g.groupby(['strat', 'sym', 'tf']):
        d = dict(strat=s, sym=m, tf=tf)
        for p in per:
            v = x[x.period == p].avgR; d[f'pos_{p}'] = round((v > 0).mean(), 2) if len(v) else np.nan
        d['med_all'] = round(x[x.period == 'all'].avgR.median(), 2)
        for p in per:
            if p != 'train' and p != 'valid': d[f'med_{p}'] = round(x[x.period == p].avgR.median(), 2)
        rows.append(d)
    return pd.DataFrame(rows)


def gross_net(syms):
    rows = []
    for f in sorted(glob.glob(f'{RES}/trades/*.csv')):
        m, tf, s = os.path.basename(f)[:-4].split('_', 2)
        if syms and m not in syms: continue
        t = pd.read_csv(f)
        if not len(t): continue
        g = (t.R + t.costR).values
        rows.append(dict(strat=s, sym=m, tf=tf, gross_avgR=round(g.mean(), 3), net_avgR=round(t.R.mean(), 3),
                         gross_pf=pf(g), cost_share=round(t.costR.mean(), 3)))
    return pd.DataFrame(rows).sort_values(['strat', 'sym', 'tf'])


def character(syms):
    rows = []
    for m in syms:
        x = E.prep(m, 'D1'); C = x['C']
        lr = np.diff(np.log(C))
        vr = {k: (pd.Series(np.log(C)).diff(k).dropna().var() / (k * lr.var())) for k in (5, 20, 60)}
        rows.append(dict(sym=m, daily_ATR_pct=round(np.nanmean(x['ATR'] / C) * 100, 2),
                         VR5=round(vr[5], 2), VR20=round(vr[20], 2), VR60=round(vr[60], 2),
                         ac1=round(pd.Series(lr).autocorr(1), 3),
                         trend_share_CHOP_lt50=round(np.mean(x['CHOP'] < 50) * 100, 1)))
    return pd.DataFrame(rows)


if __name__ == '__main__':
    suf = sys.argv[1] if len(sys.argv) > 1 else ''
    syms = suf.strip('_').split('_') if suf else []
    walkforward(suf).to_csv(f'{RES}/walkforward_summary{suf}.csv', index=False)
    robustness(suf).to_csv(f'{RES}/grid_robustness{suf}.csv', index=False)
    gn = gross_net(syms); gn.to_csv(f'{RES}/gross_vs_net{suf}.csv', index=False)
    character(syms or sorted(set(gn.sym))).to_csv(f'{RES}/market_character{suf}.csv', index=False)
    print('written', RES, suf)
