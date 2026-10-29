import pandas as pd, numpy as np, os
import os
A = os.path.join(os.path.dirname(os.path.abspath(__file__)), "backtest_csv") + os.sep
FILES = {
    ("1m", 0.5): "1minute0.5RR.csv", ("1m", 1.0): "1minute1RR.csv",
    ("3m", 0.5): "3minute0.5RR.csv", ("3m", 1.0): "3minute1RR.csv",
    ("5m", 0.5): "5minute0.5RR.csv", ("5m", 1.0): "5minute1RR.csv",
    ("15m", 0.5): "15minute0.5RR.csv", ("15m", 1.0): "15minute1RR.csv",
    ("30m", 0.5): "30minute0.5RR.csv", ("30m", 1.0): "30minute1RR.csv",
    ("1h", 0.5): "1hour0.5RR.csv", ("1h", 1.0): "1hour1RR.csv",
    ("4h", 0.5): "4hour0.5RR.csv", ("4h", 1.0): "4hour1RR.csv",
}
def money(s):
    s = str(s).strip()
    neg = s.startswith("(")
    v = float(s.strip("()").replace("$", "").replace(",", ""))
    return -v if neg else v

def load():
    out = {}
    for k, f in FILES.items():
        d = pd.read_csv(A + f)
        d = d[[c for c in d.columns if not c.startswith("Unnamed")]]
        r = pd.DataFrame({
            "date": pd.to_datetime(d["Period"], format="%m/%d/%Y"),
            "n": d["#"].astype(int),
            "net": d["Net profit"].map(money),
            "gp": d["Gross profit"].map(money),
            "gl": d["Gross loss"].map(money),
            "comm": d["Commission"].map(money),
            "win_pct": d["% Win"].str.rstrip("%").astype(float),
            "intraday_dd": d["Max. drawdown"].map(money),
            "lrg_loser": d["Lrg. loser"].map(money),
        })
        r["wins"] = np.rint(r.n * r.win_pct / 100).astype(int)
        r["losses"] = r.n - r.wins
        assert np.allclose(r.gp + r.gl, r.net, atol=0.02), k
        out[k] = r.set_index("date")
    return out

if __name__ == "__main__":
    D = load()
    for k, r in D.items():
        print(k, len(r), r.n.sum(), r.net.sum(), r.comm.sum(), r.index.min().date(), r.index.max().date())
