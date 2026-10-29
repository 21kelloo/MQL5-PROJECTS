import pandas as pd, numpy as np, itertools
from scipy import stats
daily, cal = pd.read_pickle("daily.pkl")
SPLIT = pd.Timestamp("2026-06-01")
TFS = ["3m", "5m", "15m", "30m", "1h"]
RRS = [0.5, 1.0]
NET = {k: (v.gross - v.cost) for k, v in daily.items()}
name = lambda k: f"{k[0]} {k[1]:g}RR"

# correlation of daily after-cost P&L
C = pd.DataFrame({name(k): NET[k] for k in NET if k[0] in TFS})
print("Daily P&L correlation (after costs)\n", C.corr().round(2).to_string(), "\n")

TARGET, TRAIL, HORIZON, MAXD = 3000.0, 2000.0, 30, 120
RISKS = [50, 75, 100, 125, 150, 200, 250]
rng = np.random.default_rng(7)

def boot_paths(x, nsim, L=MAXD, block=5):
    n = len(x)
    nb = int(np.ceil(L / block))
    starts = rng.integers(0, n - block + 1, size=(nsim, nb))
    idx = (starts[:, :, None] + np.arange(block)).reshape(nsim, -1)[:, :L]
    return x[idx]

def prop_sim(paths):
    eq = np.cumsum(paths, axis=1)
    peak = np.maximum(np.maximum.accumulate(eq, axis=1), 0)
    fail = eq <= peak - TRAIL
    win = eq >= TARGET
    big = paths.shape[1] + 1
    tf = np.where(fail.any(1), fail.argmax(1), big)
    tw = np.where(win.any(1), win.argmax(1), big)
    passed = tw < tf
    days = np.where(passed, tw + 1, np.nan)
    return passed.mean(), (passed & (tw < HORIZON)).mean(), (tf < tw).mean(), np.nanmedian(days) if passed.any() else np.nan

def pf_of(keys, mask):
    gp = sum(daily[k].gp[mask].sum() - (daily[k].cost[mask] * 0).sum() for k in keys)
    gl = sum(-daily[k].gl[mask].sum() for k in keys)
    cw = sum(((daily[k].cost[mask]) * 0).sum() for k in keys)
    # cost-adjusted PF: subtract costs from gross profit side proportionally is messy; use net-based PF of days
    return gp / gl

def trade_pf_after_cost(keys, mask):
    gp = gl = 0.0
    for k in keys:
        d = daily[k][mask]
        N = d.cost.sum() / max((d.n).sum(), 1)  # avg cost per trade
        losses = d.n - d.wins
        # split cost: winners pay comm+entry slip, losers pay comm+entry+exit slip (as in stats1)
        tot = d.cost.sum(); per_w = tot * (d.wins.sum() / max(d.n.sum(), 1)) * 0.75 if False else None
        gp += d.gp.sum(); gl += -d.gl.sum()
    return gp / gl

def summarize(keys, mask, risk):
    x = sum(NET[k][mask] for k in keys).values * (risk / 250.0)
    eq = np.cumsum(x)
    peak = np.maximum.accumulate(np.r_[0, eq])[1:]
    return x, eq[-1], (eq - peak).min(), x.min()

combos = []
for k in range(1, 5):
    for tfs in itertools.combinations(TFS, k):
        for rrs in itertools.product(RRS, repeat=k):
            combos.append(tuple(zip(tfs, rrs)))
print(len(combos), "combinations")

IS = cal < SPLIT; OOS = ~IS; ALL = np.ones(len(cal), bool)
res = []
for keys in combos:
    row = {"combo": " + ".join(name(k) for k in keys), "k": len(keys)}
    for tag, mask, nsim in [("IS", IS, 3000), ("OOS", OOS, 3000)]:
        best = None
        base = sum(NET[kk][mask] for kk in keys).values
        P = boot_paths(base, nsim)
        for r in RISKS:
            p_all, p30, p_fail, med = prop_sim(P * r / 250.0)
            if best is None or p30 > best[1]:
                best = (r, p30, p_all, med)
        row[f"{tag}_risk"], row[f"{tag}_p30"], row[f"{tag}_pass"], row[f"{tag}_days"] = best
    # OOS evaluated at the risk chosen in-sample (honest test)
    base = sum(NET[kk][OOS] for kk in keys).values
    p_all, p30, p_fail, med = prop_sim(boot_paths(base, 3000) * row["IS_risk"] / 250.0)
    row["OOS@ISrisk_p30"], row["OOS@ISrisk_pass"], row["OOS@ISrisk_days"] = p30, p_all, med
    gp = sum(daily[kk].gp.sum() for kk in keys); gl = -sum(daily[kk].gl.sum() for kk in keys)
    costs = sum(daily[kk].cost.sum() for kk in keys)
    row["PF_gross"] = gp / gl
    row["PF_cost"] = (gp - costs * 0.45) / (gl + costs * 0.55)  # approx split of costs between W/L
    x, net, dd, worst = summarize(keys, ALL, 250)
    row.update(net_250=net, dd_250=dd, worst_day_250=worst, ret_dd=net / -dd)
    row["trades"] = int(sum(daily[kk].n.sum() for kk in keys))
    res.append(row)
R = pd.DataFrame(res)
R.to_pickle("combos.pkl")
print("Spearman IS p30 vs OOS@ISrisk p30:", stats.spearmanr(R.IS_p30, R["OOS@ISrisk_p30"]).correlation.round(3))
pd.set_option("display.width", 250); pd.set_option("display.max_columns", 30)
cols = ["combo", "k", "trades", "PF_gross", "PF_cost", "net_250", "dd_250", "ret_dd", "IS_risk", "IS_p30", "IS_days",
        "OOS@ISrisk_p30", "OOS@ISrisk_pass", "OOS@ISrisk_days"]
print(R.sort_values("IS_p30", ascending=False)[cols].head(25).round(3).to_string(index=False))
print("\nOOS@ISrisk p30 distribution: median", R["OOS@ISrisk_p30"].median().round(3),
      " top-10-IS mean", R.sort_values("IS_p30", ascending=False)["OOS@ISrisk_p30"].head(10).mean().round(3))
