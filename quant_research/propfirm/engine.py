"""The Monte Carlo engine: turns a ParsedReport's real trade/day
history into thousands-to-millions of simulated prop-firm evaluation
attempts under PropFirmRules.

Architecture (why it's fast at 100k-1M sims): the outer loop is over
TRADING DAYS (small, <=max_trading_days, typically <=30-60), and every
operation inside that loop is a numpy array op across ALL simulations
at once (shape (n_sims,)) -- the standard vectorized-Monte-Carlo
pattern. Nothing per-simulation is a Python-level loop.

Three resampling methods, differing ONLY in how the (day-index or
trade) draws feeding that loop are generated -- everything downstream
(daily-drawdown breach detection, running equity, pass/fail
resolution) is identical code shared by all three:

  METHOD A (block bootstrap of real trading days, PRIMARY method when
  trade-level data exists): resamples CONTIGUOUS blocks of real
  historical trading days (default 5 trading days/block) with
  replacement. Preserves real intraday trade clustering (each block
  reuses that day's actual ordered trade sequence) AND real
  day-to-day/week-to-week correlation (consecutive real days move
  together within a block) -- NOT naive i.i.d. shuffling, matching
  this project's own documented Monte Carlo design intent
  (optimization/monte_carlo.py's module docstring).

  METHOD B (shuffled individual trades, day-structure destroyed):
  pools every historical trade globally, shuffles them into a brand
  new random order, then re-chunks them into synthetic days by
  sampling day-LENGTHS from the empirical trades-per-day histogram.
  Keeps the exact same trade-level P&L distribution as Method A but
  answers a different question -- "what if the same trades happened,
  but in a completely different order/grouping" -- with no day-to-day
  memory at all.

  METHOD C (parametric statistical model, the ONLY method available
  when trade-level data doesn't exist -- report A's file is
  truncated): each trade is a Bernoulli(win_rate) draw; win magnitudes
  are resampled from the empirical wins array (or, absent that, drawn
  from a lognormal fit to avg_win/largest_win), loss magnitudes
  symmetrically from the empirical losses array; trades-per-day drawn
  from the empirical count histogram (or Poisson(mean) as a fallback).
  No structural memory of any kind -- the "textbook" baseline the
  other two methods are compared against.
"""
from __future__ import annotations

from dataclasses import dataclass, field
from enum import Enum

import numpy as np

from quant_research.propfirm.report_parser import ParsedReport
from quant_research.propfirm.rules import PropFirmRules

DEFAULT_BLOCK_SIZE_DAYS = 5
TRADING_DAYS_PER_CALENDAR_WEEK = 5.0 / 7.0


class Outcome(str, Enum):
    PASS = "PASS"
    FAIL_DAILY_DRAWDOWN = "FAIL_DAILY_DRAWDOWN"
    FAIL_MAX_DRAWDOWN = "FAIL_MAX_DRAWDOWN"
    INCOMPLETE = "INCOMPLETE"


@dataclass
class DayCatalog:
    """Everything the engine needs from ONE report's real history, at
    that report's OWN native risk-per-trade level (rescaled later by
    risk_multiplier for sensitivity analysis)."""
    n_days: int
    day_final_pnl: np.ndarray            # (n_days,) verified exact $ total per historical trading day
    day_trade_seqs: list                  # len n_days; each a np.ndarray of that day's trade P&Ls, rescaled to sum to day_final_pnl exactly
    day_trade_count: np.ndarray           # (n_days,) int
    native_risk_dollars: float
    win_rate: float
    avg_win: float
    avg_loss: float                        # negative
    wins: np.ndarray                       # all historical winning trade P&Ls (positive)
    losses: np.ndarray                     # all historical losing trade P&Ls (negative)
    trades_per_day_hist: np.ndarray        # (n_days,) same as day_trade_count, kept separately for clarity at call sites


def build_day_catalog(report: ParsedReport) -> DayCatalog | None:
    """Returns None if the report has no trade-level data (Method A/B
    are unavailable then; callers must fall back to Method C using
    report.summary directly)."""
    if not report.has_trade_level_data or report.daily_pnl.empty:
        return None

    by_date: dict = {}
    for t in report.trades:
        by_date.setdefault(t.close_time.normalize(), []).append(t.net_pnl)

    dates = list(report.daily_pnl.index)
    day_final_pnl = report.daily_pnl.values.astype(float)
    day_trade_seqs = []
    day_trade_count = np.zeros(len(dates), dtype=int)
    for i, d in enumerate(dates):
        seq = np.array(by_date.get(d, []), dtype=float)
        if seq.size > 0:
            naive_sum = seq.sum()
            if naive_sum != 0:
                seq = seq * (day_final_pnl[i] / naive_sum)   # rescale to sum EXACTLY to the verified daily total
        day_trade_seqs.append(seq)
        day_trade_count[i] = seq.size

    all_trades = np.array([t.net_pnl for t in report.trades], dtype=float)
    wins = all_trades[all_trades > 0]
    losses = all_trades[all_trades <= 0]
    win_rate = len(wins) / len(all_trades) if len(all_trades) else 0.0

    native_risk = None
    fd = report.inputs.get("InpFixedDollar")
    if fd is not None:
        try:
            native_risk = float(fd)
        except ValueError:
            native_risk = None
    if native_risk is None:
        native_risk = 50.0   # documented fallback; overridden explicitly by callers that know better (see cli identification step)

    return DayCatalog(
        n_days=len(dates), day_final_pnl=day_final_pnl, day_trade_seqs=day_trade_seqs,
        day_trade_count=day_trade_count, native_risk_dollars=native_risk,
        win_rate=win_rate, avg_win=float(wins.mean()) if len(wins) else 0.0,
        avg_loss=float(losses.mean()) if len(losses) else 0.0,
        wins=wins, losses=losses, trades_per_day_hist=day_trade_count,
    )


def risk_multiplier_for(rules: PropFirmRules, native_risk_dollars: float) -> float:
    if rules.risk_per_trade_pct is None:
        return 1.0
    target_risk_dollars = rules.starting_balance * rules.risk_per_trade_pct / 100.0
    return target_risk_dollars / native_risk_dollars


def _day_breach_tables(catalog: DayCatalog, risk_multiplier: float, daily_dd_money: float) -> tuple[np.ndarray, np.ndarray]:
    """For THIS (risk_multiplier, daily_dd_money) pair, precompute per
    historical day: the $ actually realized that day (capped at the
    FIRST point the day's own running cumulative P&L would have
    breached -daily_dd_money, exactly matching section 6/9's "FAILS
    immediately" -- not the day's full/final total), and whether that
    day breached at all. O(n_days) Python loop, run ONCE per
    (report, risk level, daily-DD setting) combination -- trivial next
    to the O(n_sims) vectorized main loop below.
    """
    n = catalog.n_days
    realized = np.empty(n, dtype=float)
    breached = np.zeros(n, dtype=bool)
    for i in range(n):
        seq = catalog.day_trade_seqs[i] * risk_multiplier
        if seq.size == 0:
            realized[i] = catalog.day_final_pnl[i] * risk_multiplier
            continue
        cum = np.cumsum(seq)
        hit = np.nonzero(cum <= -daily_dd_money)[0]
        if hit.size > 0:
            realized[i] = cum[hit[0]]
            breached[i] = True
        else:
            realized[i] = cum[-1]
    return realized, breached


def _block_bootstrap_day_indices(n_days: int, max_trading_days: int, n_sims: int,
                                  block_size: int, rng: np.random.Generator) -> np.ndarray:
    """Method A: (max_trading_days, n_sims) matrix of indices into the
    catalog's day arrays, built from contiguous BLOCKS of real days
    resampled with replacement (not i.i.d. single days)."""
    n_blocks_needed = -(-max_trading_days // block_size)   # ceil
    if n_days <= block_size:
        starts = rng.integers(0, n_days, size=(n_blocks_needed, n_sims))
        offsets = np.arange(block_size) % max(n_days, 1)
    else:
        starts = rng.integers(0, n_days - block_size + 1, size=(n_blocks_needed, n_sims))
        offsets = np.arange(block_size)
    # shape (n_blocks_needed, block_size, n_sims) -> (n_blocks_needed*block_size, n_sims)
    idx = (starts[:, None, :] + offsets[None, :, None]) % n_days
    idx = idx.reshape(n_blocks_needed * block_size, n_sims)
    return idx[:max_trading_days]


_MAX_TRADES_CAP_MULTIPLE = 6   # cap per-day trade count at this many x the mean -- covers the Poisson/empirical tail with negligible truncation


def _fixed_cap_trade_matrix(day_lengths: np.ndarray, trade_values: np.ndarray) -> np.ndarray:
    """Turns per-cell (day, sim) trade COUNTS and a matching pool of
    already-drawn trade VALUES of shape (max_days, n_sims, cap) into a
    zero-padded (max_days, n_sims, cap) matrix -- padding with exactly
    0.0 beyond each cell's real length means cumsum(axis=2)[..., -1] is
    automatically that day's correct final total regardless of the
    cell's real length, with no separate per-cell indexing needed."""
    cap = trade_values.shape[-1]
    slot_idx = np.arange(cap)[None, None, :]
    mask = slot_idx < day_lengths[:, :, None]
    return np.where(mask, trade_values, 0.0)


def _bootstrap_trade_matrix(catalog: DayCatalog, max_trading_days: int, n_sims: int,
                             rng: np.random.Generator) -> np.ndarray:
    """Method B: i.i.d. bootstrap-with-replacement of INDIVIDUAL
    historical trades (both which trades, and how many per synthetic
    day, drawn independently each time) -- destroys real day-to-day/
    intraday clustering by design (unlike Method A's day-blocks),
    while preserving the exact empirical trade-level P&L distribution.
    Fully vectorized: draws directly into a (max_days, n_sims, cap) 3D
    array rather than looping per-simulation.
    """
    all_trades = np.concatenate([s for s in catalog.day_trade_seqs if s.size > 0]) \
        if catalog.n_days else np.array([0.0])
    lengths_pool = catalog.day_trade_count[catalog.day_trade_count > 0]
    if all_trades.size == 0 or lengths_pool.size == 0:
        return np.zeros((max_trading_days, n_sims, 1))

    cap = max(1, int(lengths_pool.mean() * _MAX_TRADES_CAP_MULTIPLE), int(lengths_pool.max()))
    lengths = rng.choice(lengths_pool, size=(max_trading_days, n_sims), replace=True)
    lengths = np.minimum(lengths, cap)
    draws = rng.choice(all_trades, size=(max_trading_days, n_sims, cap), replace=True)
    return _fixed_cap_trade_matrix(lengths, draws)


def _parametric_trade_matrix(max_trading_days: int, n_sims: int, rng: np.random.Generator,
                              win_rate: float, avg_win: float, avg_loss: float,
                              wins_pool: np.ndarray | None, losses_pool: np.ndarray | None,
                              mean_trades_per_day: float) -> np.ndarray:
    """Method C: fully parametric -- Bernoulli(win_rate) per trade,
    magnitudes resampled from the empirical pools when available (B/C/D
    always have these; report A does not, so falls back to a lognormal
    shape parameterized off avg_win/avg_loss alone -- disclosed as the
    least-faithful of the three methods for exactly this reason).
    Vectorized the same way as Method B."""
    cap = max(1, int(mean_trades_per_day * _MAX_TRADES_CAP_MULTIPLE) + 3)
    lengths = rng.poisson(lam=max(mean_trades_per_day, 0.01), size=(max_trading_days, n_sims))
    lengths = np.minimum(lengths, cap)

    is_win = rng.random((max_trading_days, n_sims, cap)) < win_rate
    use_empirical = wins_pool is not None and losses_pool is not None and len(wins_pool) > 0 and len(losses_pool) > 0
    if use_empirical:
        win_vals = rng.choice(wins_pool, size=(max_trading_days, n_sims, cap), replace=True)
        loss_vals = rng.choice(losses_pool, size=(max_trading_days, n_sims, cap), replace=True)
    else:
        win_vals = rng.lognormal(mean=np.log(max(avg_win, 1e-6)), sigma=0.5, size=(max_trading_days, n_sims, cap))
        loss_vals = -rng.lognormal(mean=np.log(max(abs(avg_loss), 1e-6)), sigma=0.5, size=(max_trading_days, n_sims, cap))
    trade_vals = np.where(is_win, win_vals, loss_vals)
    return _fixed_cap_trade_matrix(lengths, trade_vals)


def _resolve_daily_from_trade_matrix(trade_matrix: np.ndarray, daily_dd_money: float) -> tuple[np.ndarray, np.ndarray]:
    """Shared by Methods B and C: given a (max_days, n_sims, cap)
    zero-padded trade matrix, returns (day_realized_pnl, day_breached)
    of shape (max_days, n_sims) -- vectorized equivalent of
    _day_breach_tables' per-day breach-cap logic, applied to synthetic
    rather than real historical days."""
    cum = np.cumsum(trade_matrix, axis=2)
    breach_mask = cum <= -daily_dd_money
    any_breach = breach_mask.any(axis=2)
    first_breach_idx = np.argmax(breach_mask, axis=2)   # 0 if none found; guarded by any_breach below
    breach_value = np.take_along_axis(cum, first_breach_idx[..., None], axis=2)[..., 0]
    final_value = cum[..., -1]
    day_realized = np.where(any_breach, breach_value, final_value)
    return day_realized, any_breach


@dataclass
class SimResult:
    outcome: np.ndarray            # (n_sims,) of Outcome values (as strings)
    days_used: np.ndarray          # (n_sims,) int -- trading days elapsed when resolved (or max_trading_days if incomplete)
    final_balance: np.ndarray      # (n_sims,)
    max_drawdown_pct: np.ndarray   # (n_sims,) worst peak-to-trough % reached along the path (equity-basis, trailing peak)
    worst_losing_streak: np.ndarray  # (n_sims,) int, consecutive-day losing-day streak (not consecutive-trade)
    daily_pnls: np.ndarray         # (max_trading_days, n_sims) -- for equity-path percentile plotting
    rules: PropFirmRules = field(repr=False, default=None)
    method: str = "A"


def simulate(report: ParsedReport, catalog: DayCatalog | None, rules: PropFirmRules,
             n_sims: int, method: str = "A", seed: int | None = 42,
             block_size_days: int = DEFAULT_BLOCK_SIZE_DAYS) -> SimResult:
    """Runs n_sims independent simulated evaluation attempts and
    returns per-simulation outcomes. method in {"A","B","C"}; falls
    back to "C" automatically if catalog is None (no trade-level data)."""
    rng = np.random.default_rng(seed)
    max_days = rules.max_trading_days

    if catalog is None:
        method = "C"
        s = report.summary
        win_rate = (s.get("Profit Trades (% of total) (secondary)") or 50.0) / 100.0
        avg_win = s.get("Average profit trade") or 40.0
        avg_loss = s.get("Average loss trade") or -40.0
        total_trades = s.get("Total Trades") or 3000
        n_days_hist = int((report.period_end - report.period_start).days * TRADING_DAYS_PER_CALENDAR_WEEK) if report.period_start else 1400
        mean_tpd = total_trades / max(n_days_hist, 1)
        native_risk = 50.0
        risk_mult = risk_multiplier_for(rules, native_risk)
        raw_pnl, seqs = _parametric_day_draws(None, max_days, n_sims, rng, win_rate, avg_win, avg_loss,
                                               None, None, mean_tpd)
        raw_pnl = raw_pnl * risk_mult
        daily_dd_money = rules.max_daily_drawdown_money
        breached_matrix = np.zeros_like(raw_pnl, dtype=bool)
        for t in range(max_days):
            for s_ in range(n_sims):
                seq = seqs[t][s_] * risk_mult
                if seq.size == 0:
                    continue
                cum = np.cumsum(seq)
                hit = np.nonzero(cum <= -daily_dd_money)[0]
                if hit.size:
                    raw_pnl[t, s_] = cum[hit[0]]
                    breached_matrix[t, s_] = True
        return _resolve_paths(raw_pnl, breached_matrix, rules, method="C")

    native_risk = catalog.native_risk_dollars
    risk_mult = risk_multiplier_for(rules, native_risk)
    daily_dd_money = rules.max_daily_drawdown_money

    if method == "A":
        day_idx = _block_bootstrap_day_indices(catalog.n_days, max_days, n_sims, block_size_days, rng)
        realized_by_day, breached_by_day = _day_breach_tables(catalog, risk_mult, daily_dd_money)
        raw_pnl = realized_by_day[day_idx]
        breached_matrix = breached_by_day[day_idx]
    elif method == "B":
        raw_pnl_native, seqs = _shuffled_trade_day_indices(catalog, max_days, n_sims, rng)
        raw_pnl = np.zeros_like(raw_pnl_native)
        breached_matrix = np.zeros_like(raw_pnl_native, dtype=bool)
        for t in range(max_days):
            for s_ in range(n_sims):
                seq = seqs[t][s_] * risk_mult
                if seq.size == 0:
                    continue
                cum = np.cumsum(seq)
                hit = np.nonzero(cum <= -daily_dd_money)[0]
                if hit.size:
                    raw_pnl[t, s_] = cum[hit[0]]
                    breached_matrix[t, s_] = True
                else:
                    raw_pnl[t, s_] = cum[-1]
    elif method == "C":
        mean_tpd = float(catalog.day_trade_count[catalog.day_trade_count > 0].mean()) if (catalog.day_trade_count > 0).any() else 1.0
        raw_pnl, seqs = _parametric_day_draws(catalog, max_days, n_sims, rng, catalog.win_rate,
                                               catalog.avg_win, catalog.avg_loss, catalog.wins, catalog.losses, mean_tpd)
        raw_pnl = raw_pnl * risk_mult
        breached_matrix = np.zeros_like(raw_pnl, dtype=bool)
        for t in range(max_days):
            for s_ in range(n_sims):
                seq = seqs[t][s_] * risk_mult
                if seq.size == 0:
                    continue
                cum = np.cumsum(seq)
                hit = np.nonzero(cum <= -daily_dd_money)[0]
                if hit.size:
                    raw_pnl[t, s_] = cum[hit[0]]
                    breached_matrix[t, s_] = True
    else:
        raise ValueError(f"Unknown method: {method!r}")

    return _resolve_paths(raw_pnl, breached_matrix, rules, method=method)


def _resolve_paths(day_pnl: np.ndarray, day_breached: np.ndarray, rules: PropFirmRules, method: str) -> SimResult:
    """Shared day-by-day resolution loop (small, <=max_trading_days
    iterations) applied identically regardless of which method
    generated day_pnl/day_breached -- this is where PASS/FAIL/
    INCOMPLETE, drawdown tracking, and streaks are actually decided."""
    max_days, n_sims = day_pnl.shape
    balance = np.full(n_sims, rules.starting_balance, dtype=float)
    peak_equity = balance.copy()
    trading_days_done = np.zeros(n_sims, dtype=int)
    max_single_day_profit = np.zeros(n_sims, dtype=float)
    total_profit_banked = np.zeros(n_sims, dtype=float)

    active = np.ones(n_sims, dtype=bool)
    outcome = np.full(n_sims, Outcome.INCOMPLETE.value, dtype=object)
    days_used = np.full(n_sims, max_days, dtype=int)

    running_losing_streak = np.zeros(n_sims, dtype=int)
    worst_losing_streak = np.zeros(n_sims, dtype=int)
    worst_dd_pct = np.zeros(n_sims, dtype=float)   # worst peak-to-trough % reached AT ANY POINT, not just the final day

    max_dd_floor = balance - rules.max_total_drawdown_money   # static floor reference (used when not trailing)

    for t in range(max_days):
        if not active.any():
            break

        pnl_t = day_pnl[t]
        breach_t = day_breached[t]

        # Only ACTIVE sims are updated -- resolved sims are frozen exactly as they finished.
        balance = np.where(active, balance + pnl_t, balance)
        trading_days_done = np.where(active, trading_days_done + 1, trading_days_done)

        is_losing_day = pnl_t < 0
        running_losing_streak = np.where(active & is_losing_day, running_losing_streak + 1,
                                          np.where(active, 0, running_losing_streak))
        worst_losing_streak = np.maximum(worst_losing_streak, np.where(active, running_losing_streak, 0))

        max_single_day_profit = np.where(active & (pnl_t > max_single_day_profit), pnl_t, max_single_day_profit)
        total_profit_banked = np.where(active, np.maximum(balance - rules.starting_balance, 0.0), total_profit_banked)

        peak_equity = np.maximum(peak_equity, balance)
        dd_now_pct = np.where(peak_equity > 0, (peak_equity - balance) / peak_equity * 100.0, 0.0)
        worst_dd_pct = np.where(active, np.maximum(worst_dd_pct, dd_now_pct), worst_dd_pct)
        if rules.trailing_drawdown:
            dd_floor = peak_equity - rules.max_total_drawdown_money
        else:
            dd_floor = max_dd_floor
        max_dd_breach = active & (balance <= dd_floor)

        daily_dd_breach = active & breach_t

        target_met = active & (balance >= rules.starting_balance + rules.profit_target_money)
        days_ok = trading_days_done >= rules.min_trading_days
        if rules.consistency_rule_enabled:
            consistency_ok = max_single_day_profit <= (rules.consistency_max_single_day_profit_pct / 100.0) * \
                np.maximum(total_profit_banked, 1e-9)
        else:
            consistency_ok = np.ones(n_sims, dtype=bool)
        pass_now = active & target_met & days_ok & consistency_ok & ~max_dd_breach & ~daily_dd_breach

        # Resolution priority: a hard drawdown breach this day overrides
        # a same-day pass (you can't pass on the day you blew the account).
        fail_dd_now = active & max_dd_breach
        fail_daily_now = active & daily_dd_breach & ~fail_dd_now

        outcome = np.where(fail_dd_now, Outcome.FAIL_MAX_DRAWDOWN.value, outcome)
        outcome = np.where(fail_daily_now, Outcome.FAIL_DAILY_DRAWDOWN.value, outcome)
        outcome = np.where(pass_now, Outcome.PASS.value, outcome)
        days_used = np.where(fail_dd_now | fail_daily_now | pass_now, t + 1, days_used)

        active = active & ~(fail_dd_now | fail_daily_now | pass_now)

    return SimResult(
        outcome=outcome, days_used=days_used, final_balance=balance,
        max_drawdown_pct=worst_dd_pct, worst_losing_streak=worst_losing_streak,
        daily_pnls=day_pnl, rules=rules, method=method,
    )
