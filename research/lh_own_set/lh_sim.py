"""Liquidity Hunter V2.4 own set (swing model) on Dukascopy XAUUSD M1 bid/ask - SPEC.md, M1 edition.
User decision 2026-12-09: run on the M1 bid/ask candles we have instead of ticks (logged in README).
Intrabar path = MT5 '1 minute OHLC' model: bullish bar O-L-H-C, bearish O-H-L-C (flip=True reverses it)."""
import os, sys, time, numpy as np, pandas as pd
H = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, f'{H}/../viewer_nq_trend'); from duka_local import load
PT = 0.01; VAL = 1.0          # gold: point 0.01, $1 per point per lot
BASE = dict(look=50, offset=0, sess=(180, 1260), maxpos=7, sl=400, tp=10000, tstart=50, tdist=20, risk=0.05,
            comm=6.0, spread=(8, 11), seed=1, duka_ask=False, flip=False, slip=(0, 0), expiry_h=23, start_bal=10_000.0, maxlot=100.0, vol=None, vol_thr=None)
_D = None


def data():
    global _D
    if _D is None:
        d = load('XAUUSD'); d = d[d.index >= '2019-12-20']
        srv = d.index.tz_localize('UTC').tz_convert('America/New_York').tz_localize(None) + pd.Timedelta(hours=7)
        import vol as V
        vm = V.measures((d.index.values.astype('datetime64[m]').astype(np.int64)), d.bid_high.values, d.bid_low.values)
        _D = dict(VOL=vm, t=d.index, srv_min=(srv.hour * 60 + srv.minute).values, bo=d.bid_open.values, bh=d.bid_high.values, bl=d.bid_low.values,
                  bc=d.bid_close.values, ao=d.ask_open.values, ah=d.ask_high.values, al=d.ask_low.values, ac=d.ask_close.values)
    return _D


def run(start='2020-01-01', end='2026-10-31', **kw):
    P = dict(BASE, **kw); D = data(); rng = np.random.default_rng(P['seed'])
    t = D['t']; i0, i1 = np.searchsorted(t, pd.Timestamp(start)), np.searchsorted(t, pd.Timestamp(end))
    hi, lo = pd.Series(D['bh']), pd.Series(D['bl']); L = P['look']
    ph = ((hi > hi.rolling(L).max().shift(1)) & (hi > hi.rolling(L).max().shift(-L))).values
    pl = ((lo < lo.rolling(L).min().shift(1)) & (lo < lo.rolling(L).min().shift(-L))).values
    n = i1 - i0; spr = rng.integers(P['spread'][0], P['spread'][1] + 1, n) * PT
    tsec = (t.values[i0:i1].astype('datetime64[s]').astype(np.int64)).tolist()
    BO, BH, BL, BC = (D[k][i0:i1].tolist() for k in ('bo', 'bh', 'bl', 'bc'))
    if P['duka_ask']: AO, AH, AL, AC = (D[k][i0:i1].tolist() for k in ('ao', 'ah', 'al', 'ac'))
    else: AO, AH, AL, AC = ((np.asarray(x) + spr).tolist() for x in (BO, BH, BL, BC))
    SM = D['srv_min'][i0:i1].tolist(); PH, PL = ph[i0 - L - 1:i1 - L - 1].tolist(), pl[i0 - L - 1:i1 - L - 1].tolist()
    HV, LV = D['bh'][i0 - L - 1:i1 - L - 1].tolist(), D['bl'][i0 - L - 1:i1 - L - 1].tolist()
    GV = D['VOL'][P['vol']].values[i0:i1].tolist() if P['vol'] else None
    s0, s1 = P['sess']; slipE, slipX = P['slip']; sl, tp, ts, td = P['sl'] * PT, P['tp'] * PT, P['tstart'] * PT, P['tdist'] * PT
    bal = P['start_bal']; peak_eq = bal; mdd = 0.0; orders = []; pos = []; trades = []; lastH = lastL = None; daily = {}
    exp_s = P['expiry_h'] * 3600; srng = np.random.default_rng(P['seed'] + 99)
    sx = (lambda: srng.integers(0, slipX + 1) * PT) if slipX else (lambda: 0.0)
    se = (lambda: srng.integers(0, slipE + 1) * PT) if slipE else (lambda: 0.0)

    def close(p, px, k, why):
        nonlocal bal
        pnl = ((px - p[1]) if p[0] > 0 else (p[1] - px)) / PT * VAL * p[4] - P['comm'] * p[4]
        bal += pnl; trades.append((p[5], tsec[k], p[0], p[4], p[1], px, pnl, p[4] * P['sl'] * VAL, why))

    for k in range(n):
        T = tsec[k]; bo, ao = BO[k], AO[k]
        if orders: orders = [o for o in orders if o[4] > T]                          # expiry
        # --- open tick: gaps through pending orders / SL / TP
        keep = []
        for o in orders:
            if o[0] > 0 and ao >= o[1]: pos.append([1, ao + se(), o[2], o[3], o[5], T])
            elif o[0] < 0 and bo <= o[1]: pos.append([-1, bo - se(), o[2], o[3], o[5], T])
            else: keep.append(o)
        orders = keep; still = []
        for p in pos:
            if p[0] > 0 and bo <= p[2]: close(p, bo - sx(), k, 'SL')
            elif p[0] > 0 and bo >= p[3]: close(p, bo, k, 'TP')
            elif p[0] < 0 and ao >= p[2]: close(p, ao + sx(), k, 'SL')
            elif p[0] < 0 and ao <= p[3]: close(p, ao, k, 'TP')
            else: still.append(p)
        pos = still
        # --- OnTick at the open: trailing, then entries on the new bar
        for p in pos:
            if p[0] > 0 and bo - p[1] >= ts:
                ns = bo - td
                if ns > p[1] and ns > p[2]: p[2] = ns
            elif p[0] < 0 and p[1] - ao >= ts:
                ns = ao + td
                if ns < p[1] and ns < p[2]: p[2] = ns
        if len(pos) < P['maxpos'] and s0 <= SM[k] <= s1 and not (GV is not None and GV[k] < P['vol_thr']):
            for side, flag, val in ((1, PH[k], HV[k]), (-1, PL[k], LV[k])):
                if not flag: continue
                if side > 0:
                    if val == lastH: continue
                    lastH = val; price = round(val + P['offset'] * PT, 2)
                else:
                    if val == lastL: continue
                    lastL = val; price = round(val - P['offset'] * PT, 2)
                if len(orders) >= P['maxpos']: continue
                if any(o[0] == side and abs(o[1] - price) < PT for o in orders): continue
                if (side > 0 and price <= ao) or (side < 0 and price >= bo): continue      # wrong side -> rejected
                lots = min(P['maxlot'], max(0.01, round(bal * P['risk'] / (P['sl'] * VAL), 2)))
                orders.append((side, price, price - side * sl, price + side * tp, T + exp_s, lots))
        # --- intrabar path (bid points; ask = bid + spread or Dukascopy ask path)
        bull = BC[k] >= bo
        if bull != P['flip']: pb, pa = (bo, BL[k], BH[k], BC[k]), (ao, AL[k], AH[k], AC[k])
        else: pb, pa = (bo, BH[k], BL[k], BC[k]), (ao, AH[k], AL[k], AC[k])
        for s in (1, 2, 3):
            b0, b1, a0, a1 = pb[s - 1], pb[s], pa[s - 1], pa[s]
            if b1 > b0:      # rising: buy stops fill, buy TP, sell SL
                keep = []
                for o in orders:
                    if o[0] > 0 and a0 < o[1] <= a1: pos.append([1, o[1] + se(), o[2], o[3], o[5], T])
                    else: keep.append(o)
                orders = keep; still = []
                for p in pos:
                    if p[0] > 0 and b1 >= p[3]: close(p, p[3], k, 'TP')
                    elif p[0] < 0 and a1 >= p[2]: close(p, p[2] + sx(), k, 'SL' if p[2] > p[1] else 'TRAIL')
                    else: still.append(p)
                pos = still
                for p in pos:
                    if p[0] > 0 and b1 - p[1] >= ts:
                        ns = b1 - td
                        if ns > p[1] and ns > p[2]: p[2] = ns
            elif b1 < b0:    # falling: sell stops fill, sell TP, buy SL
                keep = []
                for o in orders:
                    if o[0] < 0 and b1 <= o[1] < b0: pos.append([-1, o[1] - se(), o[2], o[3], o[5], T])
                    else: keep.append(o)
                orders = keep; still = []
                for p in pos:
                    if p[0] < 0 and a1 <= p[3]: close(p, p[3], k, 'TP')
                    elif p[0] > 0 and b1 <= p[2]: close(p, p[2] - sx(), k, 'SL' if p[2] < p[1] else 'TRAIL')
                    else: still.append(p)
                pos = still
                for p in pos:
                    if p[0] < 0 and p[1] - a1 >= ts:
                        ns = a1 + td
                        if ns < p[1] and ns < p[2]: p[2] = ns
        # --- equity at bar close (M1 resolution)
        eq = bal + sum((((BC[k] - p[1]) if p[0] > 0 else (p[1] - AC[k])) / PT * VAL * p[4]) for p in pos) if pos else bal
        if eq > peak_eq: peak_eq = eq
        dd = (peak_eq - eq) / peak_eq
        if dd > mdd: mdd = dd
        daily[T // 86400] = eq
    tr = pd.DataFrame(trades, columns=['open_t', 'close_t', 'dir', 'lots', 'open', 'close', 'pnl', 'risk_usd', 'why'])
    tr['R'] = tr.pnl / tr.risk_usd; tr['date'] = pd.to_datetime(tr.close_t, unit='s').dt.normalize()
    eqd = pd.Series(daily); eqd.index = pd.to_datetime(eqd.index * 86400, unit='s')
    return dict(trades=tr, equity=eqd, final=bal, maxDD_eq_pct=round(100 * mdd, 2), open_at_end=len(pos), P=P)


if __name__ == '__main__':
    t0 = time.time(); data(); t1 = time.time()
    r = run(); t2 = time.time(); tr = r['trades']
    print(f'load {t1-t0:.1f}s  sim {t2-t1:.1f}s  trades {len(tr)}  final ${r["final"]:,.0f}  maxDD(equity) {r["maxDD_eq_pct"]}%')
    print(tr.why.value_counts().to_dict(), 'win%', round(100 * (tr.pnl > 0).mean(), 1), 'avgR', round(tr.R.mean(), 3))
    print(tr.groupby(tr.date.dt.year).pnl.sum().round(0).to_dict())
