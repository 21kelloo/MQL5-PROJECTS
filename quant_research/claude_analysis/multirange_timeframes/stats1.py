import pandas as pd, numpy as np
from scipy import stats
from load import load
D = load()
cal = sorted(set().union(*[set(r.index) for r in D.values()]))
cal = pd.DatetimeIndex(cal)
SPLIT = pd.Timestamp("2026-06-01")

COMM_RT = 1.24   # $ per MNQ contract round turn (assumption)
TICK = 0.50      # $ per MNQ tick

def est_contracts(k, r):
    if k[0] == "1m":
        return 35.0  # many 1m losses come in $25 steps = 50-MNQ cap; others ~20-40 -> blend 35
    if k[0] == "4h":
        return 2.0
    avg_loss = -r.gl.sum() / max(r.losses.sum(), 1)
    short = max(250 - avg_loss, 1)
    return float(np.clip(250 / (2 * short), 1, 50))

def maxdd(eq):
    peak = np.maximum.accumulate(np.r_[0, eq])[1:]
    return float((eq - peak).min())

rows = []
daily = {}
for k, r in D.items():
    s = r.net.reindex(cal, fill_value=0.0)
    N = est_contracts(k, r)
    cost = (r.n * N * (COMM_RT + TICK) + r.losses * N * TICK).reindex(cal, fill_value=0.0)
    daily[k] = pd.DataFrame({"gross": s, "cost": cost, "n": r.n.reindex(cal, fill_value=0),
                             "wins": r.wins.reindex(cal, fill_value=0), "gp": r.gp.reindex(cal, fill_value=0),
                             "gl": r.gl.reindex(cal, fill_value=0)})
    n, w = r.n.sum(), r.wins.sum()
    aw = r.gp.sum() / w; al = -r.gl.sum() / (n - w)
    be = al / (aw + al)
    p = stats.binomtest(int(w), int(n), be, alternative="greater").pvalue
    eq = s.cumsum().values
    net_c = (s - cost)
    h1 = r[r.index < SPLIT]; h2 = r[r.index >= SPLIT]
    pf = lambda x: x.gp.sum() / -x.gl.sum()
    m = s.groupby(s.index.to_period("M")).sum()
    mc = net_c.groupby(net_c.index.to_period("M")).sum()
    # cost-adjusted PF (costs added to losses side approx: GP - winners' costs, GL + losers' costs)
    gp_c = r.gp.sum() - (r.wins * N * (COMM_RT + TICK)).sum()
    gl_c = -r.gl.sum() + (r.losses * N * (COMM_RT + 2 * TICK)).sum()
    rows.append(dict(cfg=f"{k[0]} {k[1]}RR", trades=n, win=100 * w / n, be_win=100 * be, p_binom=p,
                     avg_win=aw, avg_loss=al, PF=pf(r), PF_H1=pf(h1), PF_H2=pf(h2),
                     net=s.sum(), maxDD=maxdd(eq), worst_day=s.min(), pos_months=f"{(m>0).sum()}/{len(m)}",
                     estN=N, cost_per_trade=cost.sum() / n, net_after_cost=net_c.sum(), PF_after_cost=gp_c / gl_c,
                     maxDD_after_cost=maxdd(net_c.cumsum().values), pos_months_cost=f"{(mc>0).sum()}/{len(mc)}"))
T = pd.DataFrame(rows).set_index("cfg")
pd.set_option("display.width", 250); pd.set_option("display.max_columns", 30)
print(T.round(3).to_string())
pd.to_pickle((daily, cal), "daily.pkl")
T.to_csv("config_stats.csv")
