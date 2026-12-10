"""Shared statistics for R-multiple trade lists (date, R). Used by viewer_nq_trend, premarket_box_nq, monday_dip_ftse."""
import numpy as np, pandas as pd
RNG = np.random.default_rng(20261209)


def pf(r):
    r = np.asarray(r); g, l = r[r > 0].sum(), -r[r < 0].sum()
    return g / l if l > 0 else np.inf


def max_dd(cum):
    cum = np.concatenate([[0.0], np.asarray(cum)]); return float((np.maximum.accumulate(cum) - cum).max())


def streak(r):
    best = cur = 0
    for x in r:
        cur = cur + 1 if x < 0 else 0; best = max(best, cur)
    return best


def under_water(dates, r):
    """Longest calendar days without a new equity high, and number of spells > 60 days."""
    s = pd.Series(np.asarray(r), index=pd.to_datetime(dates)).groupby(level=0).sum().cumsum()
    if s.empty: return 0, 0
    peak, peak_t, spells, longest = 0.0, s.index[0], 0, 0
    for t, v in s.items():
        if v > peak + 1e-12:
            d = (t - peak_t).days; longest = max(longest, d); spells += d > 60; peak, peak_t = v, t
    d = (s.index[-1] - peak_t).days; longest = max(longest, d); spells += d > 60
    return longest, spells


def summary(t, risk=0.01, start=10_000):
    r = t.R.values; n = len(r)
    if n == 0: return dict(trades=0)
    cum = np.cumsum(r); k = max(1, int(round(0.05 * n)))
    eq = start * np.cumprod(1 + risk * r); eqp = np.concatenate([[start], eq])
    uw, sp = under_water(t.date, r)
    return dict(trades=n, netR=round(cum[-1], 1), win=round(100 * (r > 0).mean(), 1), PF=round(pf(r), 2),
                avgR=round(r.mean(), 3), medR=round(float(np.median(r)), 2), maxDD_R=round(max_dd(cum), 1),
                lose_streak=streak(r), no_new_high_days=uw, spells_over_60d=sp,
                without_best5pct=round(np.sort(r)[:-k].sum(), 1),
                final_usd=round(eq[-1]), ret_pct=round(100 * (eq[-1] / start - 1), 1),
                maxDD_pct=round(100 * ((np.maximum.accumulate(eqp) - eqp) / np.maximum.accumulate(eqp)).max(), 1))


def yearly(t):
    return t.groupby(pd.to_datetime(t.date).dt.year).R.agg(['count', 'sum']).round(1)


def monthly_pct(t, risk=0.01):
    x = t.assign(m=pd.to_datetime(t.date).dt.to_period('M')).groupby('m').R.apply(lambda r: 100 * (np.prod(1 + risk * r) - 1))
    return x.round(2)


def boot(t, all_days, n=10_000):
    """Trade bootstrap, day bootstrap (incl. zero days) and order shuffles."""
    r = t.R.values; m = len(r)
    tb = RNG.choice(r, (n, m)).sum(1)
    daily = pd.Series(r, index=pd.DatetimeIndex(pd.to_datetime(t.date)).normalize()).groupby(level=0).sum().reindex(pd.to_datetime(all_days), fill_value=0).values
    db = RNG.choice(daily, (n, len(daily))).sum(1)
    dds = np.array([max_dd(np.cumsum(RNG.permutation(r))) for _ in range(min(n, 2000))])
    q = lambda a: {f'p{p}': round(float(np.percentile(a, p)), 1) for p in (5, 50, 95)}
    return dict(trade_boot_R=q(tb), trade_boot_pos=round(100 * (tb > 0).mean(), 1),
                day_boot_R=q(db), day_boot_pos=round(100 * (db > 0).mean(), 1), shuffle_maxDD_R=q(dds))
