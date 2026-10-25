"""Equity curve generation (module 8). Basic matplotlib output used
both as a Phase-A sanity check and as the reusable building block for
later, richer reports.
"""
from __future__ import annotations

from pathlib import Path

import matplotlib
matplotlib.use("Agg")   # headless-safe: no GUI backend required
import matplotlib.pyplot as plt
import pandas as pd

from quant_research.core.backtest_engine import BacktestResult


def plot_equity_curve(result: BacktestResult, title: str, out_path: Path) -> Path:
    times = [p.time for p in result.equity_curve]
    equity = [p.equity for p in result.equity_curve]
    balance = [p.balance for p in result.equity_curve]

    fig, (ax1, ax2) = plt.subplots(2, 1, figsize=(11, 7), sharex=True,
                                    gridspec_kw={"height_ratios": [3, 1]})
    ax1.plot(times, equity, label="Equity", linewidth=1.2)
    ax1.plot(times, balance, label="Balance", linewidth=0.8, alpha=0.6)
    ax1.set_title(title)
    ax1.set_ylabel("Account value")
    ax1.legend(loc="upper left")
    ax1.grid(alpha=0.3)

    s = pd.Series(equity, index=pd.to_datetime(times))
    running_max = s.cummax()
    dd_pct = (s - running_max) / running_max.replace(0, pd.NA) * 100.0
    ax2.fill_between(s.index, dd_pct.astype(float), 0, color="crimson", alpha=0.4)
    ax2.set_ylabel("Drawdown %")
    ax2.grid(alpha=0.3)

    fig.tight_layout()
    out_path.parent.mkdir(parents=True, exist_ok=True)
    fig.savefig(out_path, dpi=140)
    plt.close(fig)
    return out_path
