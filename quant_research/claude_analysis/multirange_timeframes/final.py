import pandas as pd, numpy as np
daily, cal = pd.read_pickle("daily.pkl")
COMM_RT, TICK = 1.24, 0.50
SPLIT = pd.Timestamp("2026-06-01")
NET = {k: (v.gross - v.cost) for k, v in daily.items()}
rng = np.random.default_rng(11)
TARGET, TRAIL, MAXD = 3000.0, 2000.0, 150

def parse(s):
    out = []
    for p in s.split(" + "):
        tf, rr = p.split(" "); out.append((tf, float(rr.replace("RR", ""))))
    return out

FINAL = ["3m 1RR", "1h 0.5RR", "3m 1RR + 1h 0.5RR",
         "3m 1RR + 15m 0.5RR + 1h 0.5RR", "3m 1RR + 30m 0.5RR + 1h 0.5RR",
         "3m 1RR + 15m 0.5RR + 30m 0.5RR + 1h 0.5RR", "3m 1RR + 5m 0.5RR + 15m 0.5RR + 1h 0.5RR"]

def boot(x, nsim, L=MAXD, block=5):
    n = len(x); nb = int(np.ceil(L / block))
    st = rng.integers(0, n - block + 1, size=(nsim, nb))
    return x[(st[:, :, None] + np.arange(block)).reshape(nsim, -1)[:, :L]]

def prop(paths):
    eq = np.cumsum(paths, 1); peak = np.maximum(np.maximum.accumulate(eq, 1), 0)
    fail = eq <= peak - TRAIL; win = eq >= TARGET; big = paths.shape[1] + 1
    tf = np.where(fail.any(1), fail.argmax(1), big); tw = np.where(win.any(1), win.argmax(1), big)
    ok = tw < tf; d = np.where(ok, tw + 1, np.nan)
    return dict(pass_=ok.mean(), fail=(tf < tw).mean(), p10=(ok & (tw < 10)).mean(), p20=(ok & (tw < 20)).mean(),
                med_days=np.nanmedian(d), p90_days=np.nanpercentile(d, 90))

def hist_roll(x):
    res = []
    for s in range(len(x) - 20):
        r = prop(x[s:][None, :]); res.append((r["pass_"], r["med_days"]))
    a = np.array(res, float)
    done = ~np.isnan(a[:, 1]) | (a[:, 0] == 0)
    return a[:, 0].mean(), np.nanmedian(a[:, 1])

def maxdd(eq):
    pk = np.maximum.accumulate(np.r_[0, eq])[1:]; return (eq - pk).min()

rows = []
for s in FINAL:
    keys = parse(s)
    x250 = sum(NET[k] for k in keys)
    x = x250.values
    # proper cost-adjusted trade PF
    gp = gl = 0.0
    for k in keys:
        d = daily[k]; losses = d.n - d.wins
        N = d.cost.sum() / (d.n.sum() * (COMM_RT + TICK) + losses.sum() * TICK)
        gp += d.gp.sum() - (d.wins * N * (COMM_RT + TICK)).sum()
        gl += -d.gl.sum() + (losses * N * (COMM_RT + 2 * TICK)).sum()
    h1, h2 = x250[cal < SPLIT], x250[cal >= SPLIT]
    m = x250.groupby(x250.index.to_period("M")).sum()
    # randomness tests on after-cost daily P&L
    obs = x.sum()
    flips = rng.choice([-1.0, 1.0], size=(20000, len(x)))
    p_signflip = ((flips * x).sum(1) >= obs).mean()
    bs = x[rng.integers(0, len(x), size=(20000, len(x)))].sum(1)
    p_boot_neg = (bs <= 0).mean()
    base = dict(combo=s, trades=int(sum(daily[k].n.sum() for k in keys)), PF_gross=sum(daily[k].gp.sum() for k in keys) / -sum(daily[k].gl.sum() for k in keys),
                PF_cost=gp / gl, net_cost_250=obs, H1_net=h1.sum(), H2_net=h2.sum(), pos_months=f"{(m>0).sum()}/{len(m)}",
                p_signflip=p_signflip, p_boot_loss=p_boot_neg)
    best = None
    P = boot(x, 20000)
    for risk in [75, 100, 125, 150, 175, 200, 250]:
        f = risk / 250.0
        r = prop(P * f)
        hp, hd = hist_roll(x * f)
        dd = maxdd(np.cumsum(x * f))
        # funded-stage risk: 95th pct max DD over 120 trading days
        P120 = P[:, :120] * f; e = np.cumsum(P120, 1); pk = np.maximum(np.maximum.accumulate(e, 1), 0)
        dd95 = np.percentile((e - pk).min(1), 5)
        row = dict(base, risk=risk, **r, hist_pass=hp, hist_med_days=hd, hist_maxDD=dd, worst_day=(x * f).min(),
                   best_day=(x * f).max(), DD95_6mo=dd95)
        rows.append(row)
R = pd.DataFrame(rows)
R.to_pickle("final.pkl")
pd.set_option("display.width", 260); pd.set_option("display.max_columns", 40)
print(R.drop_duplicates("combo")[["combo", "trades", "PF_gross", "PF_cost", "net_cost_250", "H1_net", "H2_net", "pos_months", "p_signflip", "p_boot_loss"]].round(4).to_string(index=False))
print()
print(R[["combo", "risk", "pass_", "fail", "p10", "p20", "med_days", "p90_days", "hist_pass", "hist_med_days", "hist_maxDD", "worst_day", "best_day", "DD95_6mo"]].round(3).to_string(index=False))
