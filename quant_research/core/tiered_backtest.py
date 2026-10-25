"""Tiered-clock backtest runner: splits a requested date range into
clock-resolution TIERS based on what's actually cached per timeframe,
using the finest available clock (M1) where possible and falling back
to a coarser one (M5) for older history the finer timeframe doesn't
cover. This is what lets walk-forward optimization use the ENTIRE
available dataset instead of being limited to M1's ~3.5-month window
-- see bar_data.py's module docstring for why the tiering exists (MT5's
~100,000-bar local terminal history cap, confirmed empirically and not
raiseable via chunking, session cycling, or common.ini's MaxBars).
"""
from __future__ import annotations

from dataclasses import dataclass
from datetime import datetime

import numpy as np

from quant_research.core.backtest_engine import BacktestResult, RunConfig, run_backtest
from quant_research.core.bar_data import MultiTimeframeData, NativeSeries, slice_native_series
from quant_research.core.broker_model import SymbolSpec
from quant_research.core.strategy_base import StrategyBase
from quant_research.core.timeframe import Timeframe
from quant_research.data import cache

# Finest first: prefer M1 wherever it's cached, fall back to M5 for
# older history. Order matters -- determine_clock_tiers walks this list.
#
# Deliberately NOT extended to M15: M15 is a required SIGNAL timeframe
# for this strategy (the Execution Engine's pullback candles are
# natively M5), not just a clock-resolution choice -- an M15-clock tier
# would still need real M5 bars as its "higher" timeframe, and none
# exist before M5's own coverage starts. A clock tier can only usefully
# reach as far back as the OLDEST of: (a) its own timeframe's coverage,
# (b) every OTHER required signal timeframe's coverage. M1 qualifies
# for this generalization only because it is a pure clock choice, never
# a strategy-required signal timeframe.
CLOCK_PREFERENCE = [Timeframe.M1, Timeframe.M5]


@dataclass
class ClockTier:
    clock_tf: Timeframe
    date_from: np.datetime64
    date_to: np.datetime64


_slice_series = slice_native_series


def determine_clock_tiers(symbol: str, spec_version: str, required_timeframes: list[Timeframe],
                           date_from: datetime, date_to: datetime) -> list[ClockTier]:
    """Determines, from cached series' ACTUAL coverage (not a static
    config assumption), which clock tier(s) span [date_from, date_to].

    A clock tier can only usefully reach as far back as the SHALLOWEST
    of: its own timeframe's coverage, and every OTHER required signal
    timeframe's coverage (a clock candidate whose own history is deep
    but whose strategy still needs a signal timeframe that isn't -- e.g.
    M15 as clock while M5 pullback data doesn't exist that far back --
    cannot produce real trades for the ungapped portion, so its
    effective start is bounded by that dependency, not just itself).
    """
    date_from_np = np.datetime64(date_from)
    date_to_np = np.datetime64(date_to)

    coverage: dict[Timeframe, np.datetime64] = {}
    for tf in set(CLOCK_PREFERENCE) | set(required_timeframes):
        s = cache.load_series(symbol, tf, spec_version)
        if s is not None and len(s):
            coverage[tf] = s.time[0]

    tiers: list[ClockTier] = []
    remaining_to = date_to_np
    for clock_tf in CLOCK_PREFERENCE:
        if remaining_to <= date_from_np:
            break
        if clock_tf not in coverage:
            continue
        other_required = [tf for tf in required_timeframes if tf != clock_tf]
        if any(tf not in coverage for tf in other_required):
            continue   # a required signal timeframe has no data at all -- this clock can never be used
        effective_start = max([coverage[clock_tf]] + [coverage[tf] for tf in other_required])

        tier_from = max(date_from_np, effective_start)
        if tier_from < remaining_to:
            tiers.append(ClockTier(clock_tf, tier_from, remaining_to))
            remaining_to = tier_from

    return sorted(tiers, key=lambda t: t.date_from)


def run_tiered_backtest(strategy_cls: type[StrategyBase], params: dict, symbol: str, spec: SymbolSpec,
                         date_from: datetime, date_to: datetime,
                         config: RunConfig | None = None) -> BacktestResult:
    """Runs one backtest per clock tier and concatenates deals/equity
    curves chronologically. Each tier gets a FRESH strategy instance --
    state does not carry across a clock-resolution change, consistent
    with this framework's warm-up-buffer design for walk-forward
    windows elsewhere (a tier boundary is treated like a fresh
    warm-start, not a mid-session state transfer). Balance carries
    forward tier-to-tier so the concatenated equity curve is continuous.
    """
    config = config or RunConfig()
    tiers = determine_clock_tiers(symbol, spec.spec_version, strategy_cls.required_timeframes, date_from, date_to)

    all_deals = []
    all_equity = []
    total_conflicts = 0
    running_balance = config.starting_balance

    for tier in tiers:
        clock_series = cache.load_series(symbol, tier.clock_tf, spec.spec_version)
        if clock_series is None:
            continue
        clock_sliced = _slice_series(clock_series, tier.date_from, tier.date_to)
        if len(clock_sliced) == 0:
            continue

        higher_tfs = [tf for tf in strategy_cls.required_timeframes if tf != tier.clock_tf]
        higher: dict[Timeframe, NativeSeries] = {}
        missing = False
        for tf in higher_tfs:
            s = cache.load_series(symbol, tf, spec.spec_version)
            if s is None:
                missing = True
                break
            higher[tf] = _slice_series(s, tier.date_from, tier.date_to)
        if missing:
            continue

        data = MultiTimeframeData(clock_sliced, higher)
        strategy = strategy_cls(params, spec)
        tier_config = RunConfig(magic=config.magic, starting_balance=running_balance,
                                 tie_break=config.tie_break, default_spread_points=config.default_spread_points)
        result = run_backtest(strategy, data, spec, tier_config)

        all_deals.extend(result.deals)
        all_equity.extend(result.equity_curve)
        total_conflicts += result.same_bar_conflicts
        if result.equity_curve:
            running_balance = result.equity_curve[-1].balance

    return BacktestResult(deals=all_deals, equity_curve=all_equity, same_bar_conflicts=total_conflicts)
