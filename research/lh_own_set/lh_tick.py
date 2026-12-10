"""Liquidity Hunter own set on Dukascopy XAUUSD TICKS - SPEC_v2_ticks.md. Month-by-month, state carried across months.
Fills/exits at the first tick through a level, at that tick's price. Trailing on every tick (SL change applies from the next tick)."""
import os, glob, lzma, time, numpy as np, pandas as pd
RAW = 'D:/duka_cache/raw_tick/XAUUSD'; CACHE = 'D:/duka_cache/tick_npz'; os.makedirs(CACHE, exist_ok=True)
PT = 0.01; FAC = 1000.0
BASE = dict(look=50, sess=(180, 1260), maxpos=7, sl=400, tp=10000, tstart=50, tdist=20, risk=0.05, comm=6.0, spread=(8, 11),
            seed=1, duka_ask=False, src='duka', vt_shift_ms=None, expiry_h=23, start_bal=10_000.0, maxlot=100.0, off=0.0, squeeze=400, lat_ms=0, sess_gmt=False, vol=None, vol_thr=None, tf=1, fixed_usd=None, min_spread=0, extra_spr=0)


def month_ticks(ym):
    """ticks of one month: t_ms (int64, UTC epoch ms), bid, ask (int32, price x 1000). Cached once the month is complete."""
    p = f'{CACHE}/{ym}.npz'
    if os.path.exists(p): z = np.load(p); return z['t'], z['b'], z['a']
    fs = sorted(glob.glob(f'{RAW}/{ym.replace("-", "")}*.bi5')); T, B, A = [], [], []
    for f in fs:
        raw = open(f, 'rb').read()
        if not raw: continue
        r = np.frombuffer(lzma.decompress(raw), dtype='>u4'); r = r[:len(r) // 5 * 5].reshape(-1, 5)
        h0 = int(pd.Timestamp(os.path.basename(f)[:10], tz='UTC').value // 10**6) if False else int(pd.Timestamp(f'{os.path.basename(f)[:8]} {os.path.basename(f)[8:10]}:00').value // 10**6)
        T.append(h0 + r[:, 0].astype(np.int64)); A.append(r[:, 1].astype(np.int32)); B.append(r[:, 2].astype(np.int32))
    if not T: return np.zeros(0, np.int64), np.zeros(0, np.int32), np.zeros(0, np.int32)
    t, b, a = np.concatenate(T), np.concatenate(B), np.concatenate(A)
    end = pd.Period(ym, 'M').end_time
    if pd.Timestamp(t[-1], unit='ms') > end - pd.Timedelta(days=3): np.savez(p, t=t, b=b, a=a)   # month complete -> cache
    return t, b, a


VT = 'D:/duka_cache/vantage_ticks'


def vantage_ticks(ym, shift_ms):
    """Vantage raw XAUUSD+ ticks exported from MT5 (prices x100). shift_ms converts MT5 time to UTC (checked vs Dukascopy)."""
    p = f'{VT}/XAUUSD+_{ym.replace("-", "")}.npz'
    if not os.path.exists(p): return np.zeros(0, np.int64), np.zeros(0), np.zeros(0)
    z = np.load(p); t = z['t'] - (shift_ms(z['t']) if callable(shift_ms) else shift_ms)
    return t, z['b'] / 100.0, z['a'] / 100.0


def ny7_shift(t):
    """Vantage MT5 time is New York + 7h (UTC+2 winter, UTC+3 US-DST). Verified vs Dukascopy M1 (vt_offset.py)."""
    days = t // 86_400_000; u, inv = np.unique(days, return_inverse=True)
    noon = pd.to_datetime(u * 86_400_000 + 12 * 3_600_000, unit='ms').tz_localize('UTC').tz_convert('America/New_York')
    off_h = np.array([7 + x.utcoffset().total_seconds() / 3600 for x in noon])
    return (off_h[inv] * 3_600_000).astype(np.int64)


BARSRC = {'gc': 'D:/duka_cache/GC_M1_bidask.pkl', 'vbars': 'D:/duka_cache/VT_M1_bidask.pkl'}   # SPEC v8: M1 bid/ask bars replayed as a path
_BARS = {}


def _bardf(src):
    if src not in _BARS: _BARS[src] = pd.read_pickle(BARSRC[src])
    return _BARS[src]


def bar_ticks(ym, src):
    """SPEC v8: each M1 bid bar -> 4 bid ticks (open, nearer of high/low, the other, close) at +0/15/30/45 s; ask = bid + bar spread."""
    d = _bardf(src); p = pd.Period(ym, 'M'); d = d[(d.index >= p.start_time) & (d.index <= p.end_time)]
    if not len(d): return np.zeros(0, np.int64), np.zeros(0), np.zeros(0)
    O, H, Lo, C = (d[c].values for c in ('open', 'high', 'low', 'close'))
    hf = (H - O) <= (O - Lo); f1 = np.where(hf, H, Lo); f2 = np.where(hf, Lo, H)
    b = np.stack([O, f1, f2, C], 1).ravel(); m0 = d.index.values.astype('datetime64[ms]').astype(np.int64)
    t = (m0[:, None] + np.array([0, 15000, 30000, 45000])[None, :]).ravel()
    return t, b, b + np.repeat(d.spr.values, 4)


def rv_bars(src):
    """RV = ADR5/ADR63 per server day from the bar source's own daily ranges (completed days only)."""
    import vol as V
    d = _bardf(src); mm = d.index.values.astype('datetime64[m]').astype(np.int64)
    f = pd.DataFrame({'h': d.high.values, 'l': d.low.values, 'day': V.srv_time(mm).normalize()})
    dd = f.groupby('day').agg(h=('h', 'max'), l=('l', 'min')); dr = 100 * (dd.h - dd.l) / ((dd.h + dd.l) / 2)
    return (dr.rolling(5).mean() / dr.rolling(63).mean()).shift(1)


def bars(months, src='duka', shift=0):
    """M1 BID bars from ticks for swing detection: minute -> high, low."""
    out = []
    for ym in months:
        if src in BARSRC: t, b, _ = bar_ticks(ym, src)
        elif src == 'vantage': t, b, _ = vantage_ticks(ym, shift)
        else: t, b, _ = month_ticks(ym); b = b / FAC
        if not len(t): continue
        m = t // 60000; s = np.r_[0, np.flatnonzero(np.diff(m)) + 1]
        out.append(pd.DataFrame({'m': m[s], 'h': np.maximum.reduceat(b, s), 'l': np.minimum.reduceat(b, s)}))
    return pd.concat(out, ignore_index=True)


def vol_cache(src):
    """SPEC_v3: ADR5/ADR14/HR24 for every 2026 minute of a source, from ALL available 2026 bars (completed periods only)."""
    import vol as V
    p = f'D:/duka_cache/vol_{src}.pkl'
    if os.path.exists(p): return pd.read_pickle(p)
    bb = bars([f'2026-{m:02d}' for m in range(1, 13)], src, ny7_shift if src == 'vantage' else 0)
    v = V.measures(bb.m.values, bb.h.values, bb.l.values); v.index = bb.m.values; v.to_pickle(p); return v


def rv_cache():
    """SPEC_v4: RV = ADR5/ADR63 per server day (completed days only), daily ranges from Dukascopy (M1 candles 2025 + ticks 2026)."""
    import vol as V
    p = 'D:/duka_cache/rv_daily_2024.pkl'
    if os.path.exists(p): return pd.read_pickle(p)
    d = pd.read_pickle('D:/duka_cache/XAUUSD_M1.pkl'); d = d[(d.index >= '2024-01-01') & (d.index < '2026-01-01')]
    m1 = d.index.values.astype('datetime64[m]').astype(np.int64)
    bb = bars([f'2026-{m:02d}' for m in range(1, 13)], 'duka', 0)
    mm = np.r_[m1, bb.m.values]; h = np.r_[d.bid_high.values, bb.h.values]; l = np.r_[d.bid_low.values, bb.l.values]
    f = pd.DataFrame({'h': h, 'l': l, 'day': V.srv_time(mm).normalize()})
    dd = f.groupby('day').agg(h=('h', 'max'), l=('l', 'min')); dr = 100 * (dd.h - dd.l) / ((dd.h + dd.l) / 2)
    rv = (dr.rolling(5).mean() / dr.rolling(63).mean()).shift(1); rv.to_pickle(p); return rv


def run(start='2026-01-01', end='2026-12-09', **kw):
    P = dict(BASE, **kw); rng = np.random.default_rng(P['seed']); L = P['look']
    months = [str(p) for p in pd.period_range(pd.Timestamp(start) - pd.Timedelta(days=5), pd.Timestamp(end) - pd.Timedelta(days=1), freq='M')]
    bb = bars(months, P['src'], P['vt_shift_ms'])
    if P['tf'] > 1:   # SPEC_v4: swings on M15/M30/H1 bars built from the bid ticks; detection at the open of the next bar
        bb = bb.groupby(bb.m // P['tf']).agg(m=('m', 'first'), h=('h', 'max'), l=('l', 'min')).reset_index(drop=True)
    hi, lo = bb.h, bb.l
    ph = ((hi > hi.rolling(L).max().shift(1)) & (hi > hi.rolling(L).max().shift(-L))).values
    pl = ((lo < lo.rolling(L).min().shift(1)) & (lo < lo.rolling(L).min().shift(-L))).values
    # detection at bar k uses pivot at k-L-1 (all closed bars) -> map minute -> (flagH, valH, flagL, valL)
    det = {}
    mins = bb.m.values
    for k in range(L + 1, len(bb)):
        a, c = ph[k - L - 1], pl[k - L - 1]
        if a or c: det[mins[k]] = (a, hi.values[k - L - 1], c, lo.values[k - L - 1])
    gate = None
    if P['vol']:
        if P['vol'] == 'RV':
            import vol as V
            ks = list(det.keys()); rv = (rv_bars('gc') if P['src'] == 'gc' else rv_cache()).reindex(V.srv_time(np.array(ks, dtype=np.int64)).normalize()).values; gate = dict(zip(ks, rv))
        else:
            vs = vol_cache(P['src'])[P['vol']]; gate = vs.reindex(list(det.keys())).to_dict()   # NaN (warm-up) -> allowed
    ms0, ms1 = pd.Timestamp(start).value // 6 * 10**-4 if False else pd.Timestamp(start).value // 10**6, pd.Timestamp(end).value // 10**6
    sl0, tp0, ts, td = P['sl'] * PT, P['tp'] * PT, P['tstart'] * PT, P['tdist'] * PT; sq = P['squeeze'] * PT; off = P['off'] / 100.0
    bal = P['start_bal']; peak = bal; mdd = 0.0; orders = []; pos = []; trades = []; lastH = lastL = None; daily = {}; s0, s1 = P['sess']
    stats = dict(rejected=0, placed=0, fill_slip_pts=[])

    def close(p, px, tms, why):
        nonlocal bal
        pnl = ((px - p['e']) if p['d'] > 0 else (p['e'] - px)) / PT * p['lots'] - P['comm'] * p['lots']
        bal += pnl; trades.append((p['t'], tms, p['d'], p['lots'], p['e'], px, pnl, p['lots'] * P['sl'], why, p['slip']))

    def manage(p, bt, at, tt, j0):
        """advance position p over ticks j0.. of this minute; return exit (j, px, why) or None (state updated)."""
        x = bt[j0:] if p['d'] > 0 else at[j0:]; tx = tt[j0:]
        if not len(x): return None
        e, d = p['e'], p['d']
        base = np.full(len(x), p['sl'])
        if p['sq_due'] is not None:
            q = np.searchsorted(tx, p['sq_due'])
            if q < len(x):
                newsl = e - d * sq
                base[q:] = max(p['sl'], newsl) if d > 0 else min(p['sl'], newsl)
        if d > 0:
            cand = np.where((x - e >= ts) & (x - td > e), x - td, -np.inf); rm = np.maximum.accumulate(cand)
            sle = np.maximum(base, np.r_[p['tr'], np.maximum(rm[:-1], p['tr'])])
            hit = np.flatnonzero((x <= sle) | (x >= p['tp']))
        else:
            cand = np.where((e - x >= ts) & (x + td < e), x + td, np.inf); rm = np.minimum.accumulate(cand)
            sle = np.minimum(base, np.r_[p['tr'], np.minimum(rm[:-1], p['tr'])])
            hit = np.flatnonzero((x >= sle) | (x <= p['tp']))
        if len(hit):
            j = hit[0]; px = x[j]
            if P['src'] in BARSRC and j > 0:   # SPEC v8 amendment 1: bar path -> stop/TP fills at the level unless the path gapped through it
                if d > 0: px = max(px, sle[j]) if x[j] <= sle[j] else min(px, p['tp'])
                else: px = min(px, sle[j]) if x[j] >= sle[j] else max(px, p['tp'])
            if (d > 0 and px >= p['tp']) or (d < 0 and px <= p['tp']): why = 'TP'
            elif (d > 0 and px > e) or (d < 0 and px < e): why = 'TRAIL'
            elif p['sq_due'] is not None and tx[j] >= p['sq_due'] and sq < sl0: why = 'SQUEEZE_SL'
            else: why = 'SL'
            return j0 + j, px, why
        if p['sq_due'] is not None and np.searchsorted(tx, p['sq_due']) < len(x):
            p['sl'] = base[-1]; p['sq_due'] = None
        p['tr'] = (max(p['tr'], rm[-1]) if d > 0 else min(p['tr'], rm[-1]))
        return None

    for ym in months:
        if P['src'] in BARSRC: t, b, a = bar_ticks(ym, P['src'])
        elif P['src'] == 'vantage': t, b, a = vantage_ticks(ym, P['vt_shift_ms'])
        else:
            t, b, a = month_ticks(ym); b, a = b / FAC, a / FAC
        if not len(t): continue
        keep = (t >= ms0) & (t < ms1); t, b, a = t[keep], b[keep], a[keep]
        if P['min_spread']: a = np.maximum(a, b + P['min_spread'] * PT)      # spread stress: account spread at least X points
        if P['extra_spr']: a = a + P['extra_spr'] * PT                        # SPEC v8 stress: spread widened by X points
        if not len(t): continue
        m = t // 60000; st = np.r_[0, np.flatnonzero(np.diff(m)) + 1]; en = np.r_[st[1:], len(t)]
        spr = rng.integers(P['spread'][0], P['spread'][1] + 1, len(st)) * PT
        srv = pd.to_datetime(m[st] * 60000, unit='ms') if P['sess_gmt'] else             (pd.to_datetime(m[st] * 60000, unit='ms').tz_localize('UTC').tz_convert('America/New_York').tz_localize(None) + pd.Timedelta(hours=7))
        smin = (srv.hour * 60 + srv.minute).values
        for k in range(len(st)):
            i0, i1 = st[k], en[k]; tt = t[i0:i1]; bt = b[i0:i1]; at = a[i0:i1] if (P['duka_ask'] or P['src'] != 'duka') else bt + spr[k]; T0 = tt[0]
            if orders: orders = [o for o in orders if o['exp'] > T0]
            # entries on the new bar (first tick), before the minute's ticks are processed
            mm = m[i0]
            if P['expiry_h'] is None and mm in det:   # SPEC_v4: no time expiry - a newly detected swing cancels the older pending order(s) of that side
                if det[mm][0]: orders = [o for o in orders if o['d'] < 0]
                if det[mm][2]: orders = [o for o in orders if o['d'] > 0]
            if mm in det and len(pos) < P['maxpos'] and s0 <= smin[k] <= s1 and not (gate is not None and gate.get(mm, np.nan) < P['vol_thr']):
                fH, vH, fL, vL = det[mm]
                for side, flag, val in ((1, fH, vH), (-1, fL, vL)):
                    if not flag: continue
                    if side > 0:
                        if val == lastH: continue
                        lastH = val; price = round(val * (1 - off), 2)
                    else:
                        if val == lastL: continue
                        lastL = val; price = round(val * (1 + off), 2)
                    if len(orders) >= P['maxpos'] or any(o['d'] == side and abs(o['p'] - price) < PT for o in orders): continue
                    if (side > 0 and price <= at[0]) or (side < 0 and price >= bt[0]): stats['rejected'] += 1; continue
                    lots = (round(P['fixed_usd'] / P['sl'], 2) if P['fixed_usd'] else min(P['maxlot'], max(0.01, round(bal * P['risk'] / P['sl'], 2))))   # SPEC_v5: fixed $
                    orders.append(dict(d=side, p=price, exp=(T0 + P['expiry_h'] * 3600_000) if P['expiry_h'] is not None else np.inf, lots=lots)); stats['placed'] += 1
            # positions open at minute start
            still = []
            for p in pos:
                r = manage(p, bt, at, tt, 0)
                if r: close(p, r[1], tt[r[0]], r[2])
                else: still.append(p)
            pos = still
            # pending fills inside the minute
            if orders:
                left = []
                for o in orders:
                    if o['d'] > 0: f = np.flatnonzero(at >= o['p'])
                    else: f = np.flatnonzero(bt <= o['p'])
                    if not len(f): left.append(o); continue
                    j = f[0]; e = at[j] if o['d'] > 0 else bt[j]
                    if P['src'] in BARSRC and j > 0: e = o['p']   # SPEC v8 amendment 1: stop order fills at its price inside a bar
                    slip = (e - o['p']) * o['d'] / PT
                    p = dict(d=o['d'], e=e, t=tt[j], lots=o['lots'], sl=e - o['d'] * sl0, tp=e + o['d'] * tp0, tr=(-np.inf if o['d'] > 0 else np.inf),
                             sq_due=(tt[j] + P['lat_ms'] + (1 if P['lat_ms'] == 0 else 0)) if sq < sl0 else None, slip=slip)
                    stats['fill_slip_pts'].append(slip)
                    r = manage(p, bt, at, tt, j + 1)
                    if r: close(p, r[1], tt[r[0]], r[2])
                    else: pos.append(p)
                orders = left
            eq = bal + sum(((bt[-1] - p['e']) if p['d'] > 0 else (p['e'] - at[-1])) / PT * p['lots'] for p in pos) if pos else bal
            peak = max(peak, eq); mdd = max(mdd, (peak - eq) / peak); daily[T0 // 86_400_000] = eq
    tr = pd.DataFrame(trades, columns=['open_ms', 'close_ms', 'dir', 'lots', 'open', 'close', 'pnl', 'risk_usd', 'why', 'entry_slip_pts'])
    tr['R'] = tr.pnl / tr.risk_usd; tr['date'] = pd.to_datetime(tr.close_ms, unit='ms').dt.normalize()
    eqd = pd.Series(daily); eqd.index = pd.to_datetime(eqd.index * 86_400_000, unit='ms')
    fs = np.array(stats['fill_slip_pts']) if stats['fill_slip_pts'] else np.zeros(1)
    return dict(trades=tr, equity=eqd, final=bal, maxDD_eq_pct=round(100 * mdd, 2), open_at_end=len(pos), placed=stats['placed'],
                rejected=stats['rejected'], fill_slip_mean=round(float(fs.mean()), 2), fill_slip_p95=round(float(np.percentile(fs, 95)), 1), P=P)


if __name__ == '__main__':
    import sys
    s, e = sys.argv[1], sys.argv[2]; t0 = time.time(); r = run(s, e); tr = r['trades']
    print(f'{s}..{e}: {time.time()-t0:.1f}s  trades {len(tr)}  final ${r["final"]:,.0f}  maxDD {r["maxDD_eq_pct"]}%  placed {r["placed"]} rejected {r["rejected"]}  entry slip mean {r["fill_slip_mean"]} p95 {r["fill_slip_p95"]} pts')
    if len(tr): print(tr.why.value_counts().to_dict(), 'win%', round(100 * (tr.pnl > 0).mean(), 1), 'avgR', round(tr.R.mean(), 3))
