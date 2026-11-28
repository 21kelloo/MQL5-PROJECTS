"""The six strategies (SPEC.md). Each returns a list of trade dicts (see sf.rec)."""
import numpy as np, pandas as pd
from sf import *

DAY = np.timedelta64(1, 'D')


def weekdays(I, which='ct'):
    days = np.unique(I.ct_day if which == 'ct' else I.srv_day)
    return [d for d in days if pd.Timestamp(d).dayofweek < 5]


def same_ct_day(I, i, D): return i < I.n and I.ct_day[i] == D


# ------------------------------------------------------------------ 1. Vault Break
def vault_break(I, atr):
    tpv = (I.bh + I.bl + I.bc) / 3.0; vol = np.where(I.vol > 0, I.vol, 1.0)
    cpv = np.r_[0.0, np.cumsum(tpv * vol)]; cv = np.r_[0.0, np.cumsum(vol)]
    out = []
    for D in weekdays(I):
        a = I.first_at_or_after(ct_ns(D, 0))
        if not same_ct_day(I, a, D) or I.ct_min[a] >= 60: continue
        av = atr.get(D)
        if not av: continue
        noise = I.bo[a] + 0.30 * av
        iend = I.first_at_or_after(ct_ns(D, 870))
        entries, busy = 0, -1
        for t0 in range(600, 870, 30):
            i = I.first_at_or_after(ct_ns(D, t0))
            if not same_ct_day(I, i, D) or not (t0 <= I.ct_min[i] < t0 + 30): continue
            if entries >= 3 or busy >= i: continue
            p = i - 1
            if p < a or I.ct_min[p] < t0 - 30: continue
            c1 = I.bc[p]
            if c1 <= noise: continue
            vw = (cpv[p + 1] - cpv[a]) / (cv[p + 1] - cv[a])
            if c1 <= vw: continue
            e = entry_market(I, i, 1); sl, tp = e - 75.0, e + 40.0
            xi, xp, why, _ = walk(I, i, 1, e, sl, tp, iend)
            out.append(rec('VB', I, 1, i, e, sl, xi, xp, why)); entries += 1; busy = xi
    return out


# ------------------------------------------------------------------ 2. Night ORB
def night_orb(I, atr, B15, adx):
    t = B15.t.values; out = []
    for D in weekdays(I):
        on0, openT = ct_ns(D - DAY, 1380), ct_ns(D, 510)
        k0, k1 = np.searchsorted(t, on0), np.searchsorted(t, openT)
        if k1 <= k0: continue
        hi, lo = B15.h.values[k0:k1].max(), B15.l.values[k0:k1].min()
        ko = k1
        if ko >= len(t) or t[ko] >= openT + 3600 * 10 ** 9: continue
        rng = hi - lo
        if rng <= 0: continue
        pos = (B15.o.values[ko] - lo) / rng
        bias = 1 if pos >= 1 - 0.3333 else (-1 if pos <= 0.3333 else 0)
        if bias == 0: continue
        orEnd = ct_ns(D, 525)
        kk = np.flatnonzero((t >= openT) & (t < orEnd)) if False else np.arange(ko, np.searchsorted(t, orEnd))
        if len(kk) == 0: continue
        orH, orL = B15.h.values[kk].max(), B15.l.values[kk].min()
        av = atr.get(D)
        if not av: continue
        exitT = ct_ns(D, 870); iend = I.first_at_or_after(exitT)
        k = np.searchsorted(t, orEnd) + 1                            # first bar whose previous bar starts >= 08:45
        while k < len(t) and t[k] < exitT:
            if t[k - 1] < orEnd: k += 1; continue
            i = B15.i0.values[k]
            if not same_ct_day(I, i, D): break
            c1 = B15.c.values[k - 1]
            gl, gs = bias > 0 and c1 > orH, bias < 0 and c1 < orL
            if (gl or gs) and adx[k - 1] > 20.0:
                d = 1 if gl else -1; dist = 0.30 * av
                e = entry_market(I, i, d); sl = e - d * dist; tp = e + d * dist * 3.0
                xi, xp, why, _ = walk(I, i, d, e, sl, tp, iend)
                out.append(rec('NO', I, d, i, e, sl, xi, xp, why)); break
            k += 1
    return out


# ------------------------------------------------------------------ 3. RangeNAS and 4. gold range share the OCO engine
def oco_day(I, name, i_o, iclose, hi, lo, sl_fn, mkt_ok=True):
    up, dn = I.ao[i_o] >= hi, I.bo[i_o] <= lo
    if up and dn: return None
    if up or dn:
        if not mkt_ok: return None
        d = 1 if up else -1; e = entry_market(I, i_o, d); ei = i_o
    else:
        il, fl = stop_trigger(I, i_o, iclose, 1, hi); is_, fs = stop_trigger(I, i_o, iclose, -1, lo)
        if il is None and is_ is None: return None
        if is_ is None or (il is not None and il < is_): d, ei, e = 1, il, fl
        elif il is None or is_ < il: d, ei, e = -1, is_, fs
        else:
            d = 1 if abs(I.bo[il] - hi) <= abs(I.bo[il] - lo) else -1; ei = il; e = fl if d == 1 else fs
    sl = sl_fn(d, e)
    if (d == 1 and sl >= e) or (d == -1 and sl <= e): return None
    xi, xp, why, _ = walk(I, ei, d, e, sl, None, iclose)
    return rec(name, I, d, ei, e, sl, xi, xp, why)


def range_nas(I):
    out = []
    for S in weekdays(I, 'srv'):
        r0, r1 = I.first_at_or_after(srv_ns(S, 480)), I.first_at_or_after(srv_ns(S, 660))
        if r1 <= r0: continue
        m5 = np.unique(I.ns[r0:r1] // (300 * 10 ** 9))
        if len(m5) < 18: continue
        hi, lo = I.bh[r0:r1].max(), I.bl[r0:r1].min()
        if hi - lo <= 0: continue
        i_o = r1; iclose = I.first_at_or_after(srv_ns(S, 1080))
        if i_o >= I.n or I.srv_day[i_o] != S or I.srv_min[i_o] >= 1080 or iclose >= I.n: continue
        r = oco_day(I, 'RN', i_o, iclose, hi, lo, lambda d, e: lo if d == 1 else hi)
        if r: out.append(r)
    return out


def gold_range(I, pct=None):
    out = []; name = 'RG' if pct is None else 'RG1pct'
    labels = np.unique(((pd.DatetimeIndex(I.ct) - pd.Timedelta(hours=17)).normalize() + pd.Timedelta(days=1)).values)
    for L in labels:
        if pd.Timestamp(L).dayofweek >= 5: continue
        s0 = L - DAY                                                 # session starts at 17:00 CT the day before
        r0, r1 = I.first_at_or_after(ct_ns(s0, 1020 + 100)), I.first_at_or_after(ct_ns(s0, 1020 + 400))
        if r1 <= r0: continue
        if len(np.unique(I.ns[r0:r1] // (300 * 10 ** 9))) < 30: continue
        hi, lo = I.bh[r0:r1].max(), I.bl[r0:r1].min(); size = hi - lo
        if size <= 0: continue
        i_o = r1
        if i_o >= I.n or I.ns[i_o] > ct_ns(s0, 1020 + 430): continue   # max 30 min late
        closeMin = 1135 if pd.Timestamp(L).dayofweek == 4 else 1140
        iclose = I.first_at_or_after(ct_ns(s0, 1020 + closeMin))
        if iclose >= I.n: continue
        if pct is None: fn = lambda d, e: (hi - size) if d == 1 else (lo + size)
        else: fn = lambda d, e: e * (1 - d * pct / 100.0)
        r = oco_day(I, name, i_o, iclose, hi, lo, fn)
        if r: out.append(r)
    return out


# ------------------------------------------------------------------ 5. NasMom (+ 15:55 CT flatten)
def nasmom(I, B5):
    t = B5.t.values; ema = B5.c.ewm(span=12, adjust=False).mean().values
    pc = np.r_[np.nan, B5.c.values[:-1]]
    tr = np.nanmax(np.vstack([B5.h.values - B5.l.values, np.abs(B5.h.values - pc), np.abs(B5.l.values - pc)]), axis=0)
    atr = pd.Series(tr).rolling(14).mean().values
    start_of = {int(i0): k for k, i0 in enumerate(B5.i0.values)}
    out = []
    for D in weekdays(I):
        ts = ct_ns(D, 510); k = np.searchsorted(t, ts)
        if k >= len(t) or t[k] != ts: continue
        if not B5.c.values[k] > ema[k]: continue                    # long only
        i = I.first_at_or_after(ct_ns(D, 515))
        if not same_ct_day(I, i, D) or I.ct_min[i] > 525: continue
        e = entry_market(I, i, 1); sl = e * (1 - 0.006); R = e * 0.006; opened = I.ns[i]
        st = {'best': e}

        def hook(j, sl_now):
            kb = start_of.get(j)
            if kb is None or kb == 0: return sl_now, False
            b1 = kb - 1
            if t[b1] + 300 * 10 ** 9 > opened: st['best'] = max(st['best'], B5.h.values[b1])
            if st['best'] - e < 0.5 * R or not np.isfinite(atr[b1]): return sl_now, False
            cand = st['best'] - 6.0 * atr[b1]
            if cand < e: return sl_now, False                         # profit-only mode, lock 0 R
            if cand > sl_now + 0.125 and cand < I.bo[j]: return cand, False
            return sl_now, False
        iend = I.first_at_or_after(ct_ns(D, 955))
        xi, xp, why, fsl = walk(I, i, 1, e, sl, None, iend, hook)
        out.append(rec('NM', I, 1, i, e, sl, xi, xp, why, {'final_sl': fsl}))
    return out


# ------------------------------------------------------------------ 6. CE50
def ce50(I, B15):
    t = B15.t.values; out = []
    start_of = {int(i0): k for k, i0 in enumerate(B15.i0.values)}
    for D in weekdays(I):
        r0, r1 = I.first_at_or_after(ct_ns(D, 450)), I.first_at_or_after(ct_ns(D, 510))
        if r1 - r0 < 50: continue
        hi, lo = I.bh[r0:r1].max(), I.bl[r0:r1].min(); mid = (hi + lo) / 2
        s1 = I.first_at_or_after(ct_ns(D, 513))
        if s1 - r1 < 3 or I.ns[s1 - 1] != ct_ns(D, 512): continue
        sc = I.bc[s1 - 1]
        if sc == mid: continue
        d = 1 if sc > mid else -1
        i = s1
        if not same_ct_day(I, i, D) or I.ct_min[i] > 516: continue
        slv = lo if d == 1 else hi
        if (d == 1 and slv >= I.bo[i]) or (d == -1 and slv <= I.ao[i]): continue
        e = entry_market(I, i, d); opened = I.ns[i]; kfrom = np.searchsorted(t, ct_ns(D, 450))

        def hook(j, sl_now):
            kb = start_of.get(j)
            if kb is None: return sl_now, False
            best = 0.0
            for k in range(kfrom + 1, kb - 1):                       # completed bars kfrom..kb-1, swing needs k-1 and k+1
                if t[k + 1] + 900 * 10 ** 9 <= opened: continue
                if d == 1 and B15.l.values[k] < B15.l.values[k - 1] and B15.l.values[k] < B15.l.values[k + 1]:
                    best = B15.l.values[k] if best == 0.0 else max(best, B15.l.values[k])
                if d == -1 and B15.h.values[k] > B15.h.values[k - 1] and B15.h.values[k] > B15.h.values[k + 1]:
                    best = B15.h.values[k] if best == 0.0 else min(best, B15.h.values[k])
            if best == 0.0: return sl_now, False
            better = best > sl_now + 0.125 if d == 1 else best < sl_now - 0.125
            if not better: return sl_now, False
            if (d == 1 and I.bo[j] <= best) or (d == -1 and I.ao[j] >= best): return sl_now, True
            return best, False
        iend = I.first_at_or_after(ct_ns(D, 900))
        xi, xp, why, fsl = walk(I, i, d, e, slv, None, iend, hook)
        out.append(rec('CE50', I, d, i, e, slv, xi, xp, why, {'final_sl': fsl}))
    return out
