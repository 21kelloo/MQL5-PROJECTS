"""Performance statistics computed post-hoc from a BacktestResult.
Nothing here is part of the EA port -- these are standard research
metrics applied to whatever deals/equity curve a strategy produced.
"""
from __future__ import annotations

from dataclasses import dataclass
from typing import Optional

import numpy as np
import pandas as pd

from quant_research.core.backtest_engine import BacktestResult, EquityPoint
from quant_research.core.strategy_base import Deal

TRADING_DAYS_PER_YEAR = 252


@dataclass
class PerformanceStats:
    total_trades: int
    wins: int
    losses: int
    win_rate: float
    net_profit: float
    gross_profit: float
    gross_loss: float
    profit_factor: float
    expectancy: float
    avg_win: float
    avg_loss: float
    largest_win: float
    largest_loss: float
    max_drawdown: float
    max_drawdown_pct: float
    sharpe: float
    sortino: float
    calmar: float          # CAGR / |max_drawdown_pct| -- equivalent to "MAR ratio" (same standard formula, industry-synonymous)
    recovery_factor: float  # net_profit / |max_drawdown| (money terms)
    cagr: float
    total_return_pct: float
    same_bar_sl_tp_conflicts: int

    @property
    def mar_ratio(self) -> float:
        return self.calmar


def _equity_series(equity_curve: list[EquityPoint]) -> pd.Series:
    idx = pd.to_datetime([p.time for p in equity_curve])
    return pd.Series([p.equity for p in equity_curve], index=idx)


def _daily_returns(equity_curve: list[EquityPoint]) -> pd.Series:
    s = _equity_series(equity_curve)
    if s.empty:
        return s
    daily = s.resample("1D").last().ffill()
    return daily.pct_change().dropna()


def max_drawdown(equity_curve: list[EquityPoint]) -> tuple[float, float]:
    """Returns (max_drawdown_in_money, max_drawdown_pct)."""
    if not equity_curve:
        return 0.0, 0.0
    values = np.array([p.equity for p in equity_curve])
    running_max = np.maximum.accumulate(values)
    dd = values - running_max
    dd_pct = np.divide(dd, running_max, out=np.zeros_like(dd), where=running_max != 0)
    return float(dd.min()), float(dd_pct.min() * 100.0)


def sharpe_ratio(daily_returns: pd.Series, risk_free_annual: float = 0.0,
                  periods_per_year: int = TRADING_DAYS_PER_YEAR) -> float:
    if daily_returns.empty or daily_returns.std(ddof=0) == 0:
        return 0.0
    rf_daily = risk_free_annual / periods_per_year
    excess = daily_returns - rf_daily
    return float(excess.mean() / excess.std(ddof=0) * np.sqrt(periods_per_year))


def sortino_ratio(daily_returns: pd.Series, risk_free_annual: float = 0.0,
                   periods_per_year: int = TRADING_DAYS_PER_YEAR) -> float:
    if daily_returns.empty:
        return 0.0
    rf_daily = risk_free_annual / periods_per_year
    excess = daily_returns - rf_daily
    downside = excess[excess < 0]
    if downside.empty:
        # No downside deviations at all (e.g. zero trades, or every
        # return >= 0): pandas' .std() on an empty Series is NaN, not 0,
        # so this must be checked BEFORE computing downside_std -- the
        # previous `not downside_std or downside_std == 0` guard never
        # catches NaN (bool(nan) is truthy), silently propagating NaN
        # into every downstream weighted objective score.
        return 0.0
    downside_std = downside.std(ddof=0)
    if not downside_std or downside_std == 0:
        return 0.0
    return float(excess.mean() / downside_std * np.sqrt(periods_per_year))


def compute_stats(result: BacktestResult, starting_balance: float) -> PerformanceStats:
    deals = result.deals
    net_profits = [d.net_profit for d in deals]
    wins = [p for p in net_profits if p > 0]
    losses = [p for p in net_profits if p <= 0]

    gross_profit = sum(wins)
    gross_loss = sum(losses)   # <= 0
    net_profit = gross_profit + gross_loss

    dd_money, dd_pct = max_drawdown(result.equity_curve)
    daily_returns = _daily_returns(result.equity_curve)
    sharpe = sharpe_ratio(daily_returns)
    sortino = sortino_ratio(daily_returns)

    if result.equity_curve:
        start_t = result.equity_curve[0].time
        end_t = result.equity_curve[-1].time
        years = max((pd.Timestamp(end_t) - pd.Timestamp(start_t)).days / 365.25, 1e-9)
        end_equity = result.equity_curve[-1].equity
        total_return_pct = (end_equity / starting_balance - 1.0) * 100.0 if starting_balance else 0.0
        cagr = ((end_equity / starting_balance) ** (1.0 / years) - 1.0) * 100.0 if starting_balance > 0 and end_equity > 0 else float("-inf")
    else:
        total_return_pct = 0.0
        cagr = 0.0

    calmar = (cagr / abs(dd_pct)) if dd_pct != 0 else 0.0
    recovery_factor = (net_profit / abs(dd_money)) if dd_money != 0 else (float("inf") if net_profit > 0 else 0.0)

    return PerformanceStats(
        total_trades=len(deals),
        wins=len(wins),
        losses=len(losses),
        win_rate=(len(wins) / len(deals) * 100.0) if deals else 0.0,
        net_profit=net_profit,
        gross_profit=gross_profit,
        gross_loss=gross_loss,
        profit_factor=(gross_profit / abs(gross_loss)) if gross_loss != 0 else (float("inf") if gross_profit > 0 else 0.0),
        expectancy=(net_profit / len(deals)) if deals else 0.0,
        avg_win=(sum(wins) / len(wins)) if wins else 0.0,
        avg_loss=(sum(losses) / len(losses)) if losses else 0.0,
        largest_win=max(wins) if wins else 0.0,
        largest_loss=min(losses) if losses else 0.0,
        max_drawdown=dd_money,
        max_drawdown_pct=dd_pct,
        sharpe=sharpe,
        sortino=sortino,
        calmar=calmar,
        recovery_factor=recovery_factor,
        cagr=cagr,
        total_return_pct=total_return_pct,
        same_bar_sl_tp_conflicts=result.same_bar_conflicts,
    )
