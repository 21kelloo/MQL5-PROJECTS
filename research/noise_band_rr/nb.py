"""Noise band with fixed stop / RR on US100, GER40, XAUUSD - exactly SPEC.md."""
import os, numpy as np, pandas as pd
H = os.path.dirname(os.path.abspath(__file__)); OUT = f'{H}/results'; os.makedirs(OUT, exist_ok=True)
DUKA = '/home/claude/fxresearch/duka/'
MK = {  # file, tz, anchor minute (local), session length, label shift (days), commission
    'US100': ('US100_M1A_bidask.pkl', 'America/New_York', 570, 390, 0, 0.0),
    'GER40': ('GER40_M1L_bidask.pkl', 'Europe/Berlin', 540, 510, 0, 0.0),
    'XAUUSD': ('XAUUSD_M1L_bidask.pkl', 'America/New_York', 1080, 1380, 1, 0.07)}
STOPS = ['S1_bandVWAP', 'S2_opposite', 'S3_half_width', 'S4_one_width', 'S5_0.5pct', 'S6_1pct']
RRS = [0.5, 1, 1.5, 2, 2.5, 3, 4]
START, END = '2014-01-01', '2026-10-30'


def matrices(mkt):
    f, tz, a, L, sh, _ = MK[mkt]
    d = pd.read_pickle(DUKA + f); d = d[(d.index >= '2013-10-01') & (d.index < '2026-10-31')]
    loc = d.index.tz_localize('UTC').tz_convert(tz).tz_localize(None) - pd.Timedelta(minutes=a)
    lab = loc.normalize() + pd.Timedelta(days=sh); k = (loc.hour * 60 + loc.minute).values
    keep = (k < L) & (lab.dayofweek < 5)
    lab, k, d = lab[keep], k[keep], d[keep]
    days = np.unique(lab.values); S = len(days); row = np.searchsorted(days, lab.values)
    M = {}
    for c in ('open', 'high', 'low', 'close', 'open_ask', 'high_ask', 'low_ask', 'close_ask', 'volume'):
        m = np.full((S, L), np.nan); m[row, k] = d[c].values; M[c] = m
    return pd.to_datetime(days), M, L


def first(mask, start=0):
    i = np.argmax(mask[start:]); return start + i if mask[start:][i] else -1


def run(mkt):
    days, M, L = matrices(mkt); comm = MK[mkt][5]
    bo, bh, bl, bc = M['open'], M['high'], M['low'], M['close']; ao, ah, al = M['open_ask'], M['high_ask'], M['low_ask']
    cf = pd.DataFrame(bc).ffill(axis=1).values
    full = np.isfinite(bc).sum(1) >= 0.8 * L
    tpx = (bh + bl + bc) / 3.0; vol = np.nan_to_num(M['volume'])
    out = []
    for j in range(1, len(days)):
        if days[j] < pd.Timestamp(START) or not full[j]: continue
        hist = [x for x in range(j - 1, -1, -1) if full[x]][:14]
        if len(hist) < 14: continue
        k0 = first(np.isfinite(bo[j, :15]))
        if k0 < 0: continue
        O = bo[j, k0]
        prev = np.flatnonzero(np.isfinite(bc[j - 1])); 
        if len(prev) == 0: continue
        C1 = bc[j - 1, prev[-1]]
        mv = np.abs(cf[hist] - np.array([bo[x, first(np.isfinite(bo[x]))] for x in hist])[:, None])
        sig = np.nanmean(mv, 0); UB = max(O, C1) + sig; LB = min(O, C1) - sig
        pv = np.nancumsum(np.nan_to_num(tpx[j]) * vol[j]); cv = np.cumsum(vol[j])
        vw = np.where(cv > 0, pv / np.where(cv > 0, cv, 1), np.nan)
        sigk = None
        for k in range(30, L - 29, 30):
            P, m = cf[j, k - 1], k - 1
            if not np.isfinite(P): continue
            if P > UB[m]: sigk = (1, k, m); break
            if P < LB[m]: sigk = (-1, k, m); break
        if sigk is None: continue
        dr, k, m = sigk
        ek = first(np.isfinite(bo[j, k:k + 6]))
        if ek < 0: continue
        ek += k; F = L - 1
        e = ao[j, ek] if dr == 1 else bo[j, ek]; spr = ao[j, ek] - bo[j, ek]
        w = UB[m] - LB[m]
        lv = {'S1_bandVWAP': max(UB[m], vw[m]) if dr == 1 else min(LB[m], vw[m]), 'S2_opposite': LB[m] if dr == 1 else UB[m],
              'S3_half_width': e - dr * 0.5 * w, 'S4_one_width': e - dr * w, 'S5_0.5pct': e * (1 - dr * 0.005), 'S6_1pct': e * (1 - dr * 0.01)}
        # exit-side arrays from the entry minute to the flat minute
        if dr == 1: xo, xh, xl = bo[j, ek:F + 1], bh[j, ek:F + 1], bl[j, ek:F + 1]
        else: xo, xh, xl = ao[j, ek:F + 1], ah[j, ek:F + 1], al[j, ek:F + 1]
        fin = np.flatnonzero(np.isfinite(xo)); tx = xo[fin[-1]]
        for s, sl in lv.items():
            if not np.isfinite(sl): continue
            risk = dr * (e - sl)
            if risk <= 2 * spr or risk <= 0: continue
            hit = (xl <= sl) if dr == 1 else (xh >= sl)
            si = first(hit)
            sfill = None if si < 0 else (sl if si == 0 else (min(sl, xo[si]) if dr == 1 else max(sl, xo[si])))
            for rr in RRS:
                tp = e + dr * rr * risk
                th = (xh >= tp) if dr == 1 else (xl <= tp); th[0] = False
                ti = first(th)
                if si >= 0 and (ti < 0 or si <= ti): x, why = sfill, 'sl'
                elif ti >= 0: x, why = tp, 'tp'
                else: x, why = tx, 'time'
                out.append((mkt, days[j], dr, ek, s, rr, (dr * (x - e) - comm) / risk, risk, why))
    t = pd.DataFrame(out, columns=['mkt', 'day', 'dir', 'k', 'stop', 'rr', 'R', 'risk', 'why'])
    t.to_pickle(f'{OUT}/trades_{mkt}.pkl'); return t


def st(r):
    w, l = r[r > 0].sum(), -r[r < 0].sum()
    return dict(n=len(r), pf=round(w / l, 3) if l > 0 else np.nan, net=round(r.sum(), 1), win=round(100 * (r > 0).mean(), 1))


if __name__ == '__main__':
    import sys
    pd.set_option('display.width', 250); pd.set_option('display.max_rows', 300)
    allrows = []; picks = []
    for mkt in (sys.argv[1:] or MK):
        t = run(mkt)
        IS = t[t.day <= '2019-12-31']; OS = t[t.day >= '2020-01-01']
        g = []
        for (s, rr), x in t.groupby(['stop', 'rr']):
            a, b = st(IS[(IS.stop == s) & (IS.rr == rr)].R), st(OS[(OS.stop == s) & (OS.rr == rr)].R)
            g.append(dict(mkt=mkt, stop=s, rr=rr, is_n=a['n'], is_pf=a['pf'], is_net=a['net'], is_win=a['win'], os_n=b['n'], os_pf=b['pf'], os_net=b['net'], os_win=b['win']))
        G = pd.DataFrame(g)
        G['plateau'] = G.groupby('stop').is_pf.transform(lambda p: p.rolling(3, center=True, min_periods=2).mean())
        el = G[(G.is_pf >= 1.10) & (G.is_net > 0) & (G.is_n >= 100)]
        if len(el):
            p = el.sort_values('plateau', ascending=False).iloc[0]
            picks.append(dict(mkt=mkt, stop=p.stop, rr=p.rr, is_pf=p.is_pf, plateau=round(p.plateau, 3), os_n=p.os_n, os_pf=p.os_pf, os_net=p.os_net,
                              verdict='PASS' if (p.os_pf >= 1.10 and p.os_net > 0) else 'FAIL'))
        else: picks.append(dict(mkt=mkt, verdict='FAIL - nothing eligible in-sample'))
        allrows.append(G); print(G.round(3).to_string(index=False)); print()
    pd.concat(allrows).to_csv(f'{OUT}/grid.csv', index=False)
    P = pd.DataFrame(picks); P.to_csv(f'{OUT}/picks.csv', index=False); print(P.to_string(index=False))
