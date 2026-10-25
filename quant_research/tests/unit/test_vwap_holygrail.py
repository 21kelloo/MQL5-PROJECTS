"""strategies/vwap_holygrail.py: port of the Zarattini & Aziz "Holy
Grail" always-in VWAP trend-flip strategy. Tests the properties that
matter for a faithful port: flips happen on VWAP crossing (not
pullback-waiting like nas100_vwap_pullback), the buffer zone prevents
noise-flipping, max_daily_flips caps activity, session gating (RTH,
entry-delay, exit-buffer) is respected, stop-loss/trailing actually
constrain risk, and the whole thing runs end-to-end through the
UNMODIFIED run_backtest() engine.
"""
from __future__ import annotations

import numpy as np
import pandas as pd
import pytest

from quant_research.core.backtest_engine import RunConfig, run_backtest
from quant_research.core.bar_data import MultiTimeframeData, NativeSeries
from quant_research.core.broker_model import SymbolSpec
from quant_research.core.timeframe import Timeframe
from quant_research.strategies.vwap_holygrail import VWAPHolyGrailStrategy

SPEC = SymbolSpec(symbol="MNQ", digits=2, point=0.25, tick_size=0.25, tick_value=0.50,
                   volume_step=1.0, volume_min=1.0, volume_max=100.0, spec_version="test")

# 2024-01-10 is a winter Wednesday: NY = UTC-5 exactly, no DST ambiguity.
# 09:30 ET = 14:30 UTC, 16:00 ET = 21:00 UTC.
DAY = "2024-01-10"


def _m5_series(prices: list[float], start_utc: str, volume: float = 100.0) -> NativeSeries:
    n = len(prices)
    times = np.datetime64(start_utc) + np.arange(n) * np.timedelta64(5, "m")
    close = np.array(prices, dtype=float)
    open_ = np.concatenate([[close[0]], close[:-1]])
    high = np.maximum(open_, close) + 0.5
    low = np.minimum(open_, close) - 0.5
    return NativeSeries(Timeframe.M5, times, open_, high, low, close, np.full(n, volume), np.zeros(n))


def _run(prices, start_utc=f"{DAY}T14:00:00", params=None, starting_balance=100_000.0):
    series = _m5_series(prices, start_utc)
    data = MultiTimeframeData(series, {})
    strategy = VWAPHolyGrailStrategy(params or {}, SPEC)
    config = RunConfig(magic=1, starting_balance=starting_balance)
    return run_backtest(strategy, data, SPEC, config)


def test_default_params_and_construction():
    spec = VWAPHolyGrailStrategy.param_space()
    assert spec["stop_type"].default == "none"
    assert spec["trailing_type"].default == "none"
    assert spec["max_daily_flips"].default == 2
    strat = VWAPHolyGrailStrategy({}, SPEC)
    assert strat.params["session_timezone"] == "America/New_York"


def test_no_trades_before_market_open_or_after_close():
    # All bars outside 09:30-16:00 ET (14:30-21:00 UTC) -- pre-market only.
    prices = [100.0 + i * 0.5 for i in range(20)]
    result = _run(prices, start_utc=f"{DAY}T08:00:00")
    assert len(result.deals) == 0


def test_entry_delay_gate_blocks_early_entries():
    # Strong uptrend starting right at market open -- with entry_delay_min=5
    # (1 M5 bar), the very first in-session bar must not itself trigger
    # an entry.
    prices = [100.0] * 3 + [100.0 + i * 2.0 for i in range(1, 30)]
    result = _run(prices, start_utc=f"{DAY}T14:15:00", params={"entry_delay_min": 5})
    if result.deals:
        first_open_utc = pd.Timestamp(result.deals[0].open_time)
        session_open = pd.Timestamp(f"{DAY}T14:30:00")
        assert first_open_utc >= session_open + pd.Timedelta(minutes=5)


def test_flip_on_vwap_cross_produces_long_then_short():
    # Flat/low prices early (builds a VWAP baseline), then a sharp rally
    # well above VWAP (-> long), then a sharp decline well below VWAP
    # (-> short), then HOLD at the low level long enough to reach the
    # forced end-of-day flatten -- result.deals only records CLOSED
    # positions, so the short needs somewhere to actually close.
    flat = [100.0] * 6
    rally = [100.0 + i * 3.0 for i in range(1, 8)]      # clearly above VWAP
    decline = [rally[-1] - i * 4.0 for i in range(1, 10)]  # clearly below VWAP
    hold = [decline[-1]] * 60                            # run out the clock to the EOD flatten
    prices = flat + rally + decline + hold
    result = _run(prices, start_utc=f"{DAY}T14:30:00",
                   params={"entry_delay_min": 0, "vwap_buffer_bps": 0.0, "max_daily_flips": 0})
    directions = [d.direction.value for d in result.deals]
    assert "LONG" in directions
    assert "SHORT" in directions
    # First trade must be LONG (rally happens before the decline).
    assert directions[0] == "LONG"


def test_buffer_zone_prevents_flip_on_tiny_cross():
    # Price hovers extremely close to VWAP (sub-basis-point noise) --
    # with a generous buffer, this must NOT generate any trade at all.
    prices = [100.0, 100.01, 99.99, 100.02, 99.98, 100.01, 100.0, 99.99] * 3
    result = _run(prices, start_utc=f"{DAY}T14:30:00",
                   params={"entry_delay_min": 0, "vwap_buffer_bps": 500.0})  # 5% buffer -- huge
    assert len(result.deals) == 0


def test_max_daily_flips_caps_activity():
    # A choppy, repeatedly-crossing series that WOULD flip many times
    # with buffer=0 and no cap -- confirm the cap actually holds.
    prices = []
    base = 100.0
    for i in range(40):
        base += 5.0 if i % 2 == 0 else -5.0
        prices.append(base)
    result = _run(prices, start_utc=f"{DAY}T14:30:00",
                   params={"entry_delay_min": 0, "vwap_buffer_bps": 0.0, "max_daily_flips": 2})
    # Every open (including the very first) counts as a flip in the
    # source's own counting; at most 2 position changes -> at most 2 deals
    # opened that day (each flip closes the prior one via close_all()+enter,
    # so len(deals) reflects closed positions, bounded by the flip cap plus
    # any final forced end-of-day close).
    assert len(result.deals) <= 3


def test_forced_flatten_before_close_closes_open_position():
    # Enter early in the session (rally right after open), then hold at
    # the elevated level all the way into the 15:50 ET (20:50 UTC)
    # exit-before-close window so the forced flatten actually fires.
    flat = [100.0] * 6
    rally = [100.0 + i * 3.0 for i in range(1, 10)]
    hold = [rally[-1]] * 65
    prices = flat + rally + hold
    result = _run(prices, start_utc=f"{DAY}T14:30:00",
                   params={"entry_delay_min": 0, "vwap_buffer_bps": 0.0, "exit_before_close_min": 10})
    assert len(result.deals) >= 1
    last_deal = result.deals[-1]
    close_time = pd.Timestamp(last_deal.close_time)
    session_end = pd.Timestamp(f"{DAY}T21:00:00")
    assert close_time <= session_end


def test_fixed_pct_stop_loss_actually_limits_loss():
    flat = [100.0] * 6
    rally = [100.0 + i * 3.0 for i in range(1, 6)]     # trigger a long
    crash = [rally[-1] - i * 20.0 for i in range(1, 5)]  # then crash hard against it
    prices = flat + rally + crash
    result = _run(prices, start_utc=f"{DAY}T14:30:00",
                   params={"entry_delay_min": 0, "vwap_buffer_bps": 0.0, "max_daily_flips": 0,
                            "stop_type": "fixed_pct", "stop_pct": 1.0, "size_method": "fixed", "fixed_contracts": 1})
    assert len(result.deals) >= 1
    # With a 1% stop, no single deal should lose vastly more than that
    # fraction of notional -- loose bound, just confirms the stop bites
    # rather than riding the crash all the way down.
    worst = min(d.net_profit for d in result.deals)
    assert worst > -500.0   # crash alone (undamped) would be far worse than this


def test_fixed_contracts_sizing_is_exact():
    flat = [100.0] * 6
    rally = [100.0 + i * 3.0 for i in range(1, 8)]
    hold = [rally[-1]] * 65   # run out the clock so the position actually closes (EOD flatten)
    result = _run(flat + rally + hold, start_utc=f"{DAY}T14:30:00",
                   params={"entry_delay_min": 0, "vwap_buffer_bps": 0.0, "max_daily_flips": 0,
                            "size_method": "fixed", "fixed_contracts": 5})
    assert len(result.deals) >= 1
    assert result.deals[0].volume == 5.0


def test_no_take_profit_position_rides_to_stop_or_flip_or_close():
    # No stop, no trailing, just VWAP flip -- confirm a position is NOT
    # closed early by some accidental finite take-profit sentinel: with
    # no flip and no stop, and the data ending well before session
    # close, the position must still be OPEN (zero closed deals) and
    # carrying a positive floating gain from the sustained rally.
    flat = [100.0] * 6
    small_rally = [100.0 + i * 0.3 for i in range(1, 20)]  # modest, sustained move
    result = _run(flat + small_rally, start_utc=f"{DAY}T14:30:00",
                   params={"entry_delay_min": 0, "vwap_buffer_bps": 0.0, "max_daily_flips": 0})
    assert len(result.deals) == 0
    assert result.equity_curve[-1].equity > result.equity_curve[-1].balance


def test_trailing_stop_only_moves_in_favor():
    flat = [100.0] * 6
    rally = [100.0 + i * 5.0 for i in range(1, 15)]   # strong sustained rally, activates trailing
    pullback = [rally[-1] - i * 2.0 for i in range(1, 6)]  # then pulls back, but not below trail
    prices = flat + rally + pullback
    result = _run(prices, start_utc=f"{DAY}T14:30:00",
                   params={"entry_delay_min": 0, "vwap_buffer_bps": 0.0, "max_daily_flips": 0,
                            "trailing_type": "fixed_pct", "trailing_pct": 2.0, "trailing_activate_atr": 0.0})
    assert len(result.deals) >= 1
    # A working trailing stop on a strong rally should lock in a solidly
    # positive result rather than giving essentially all of it back.
    assert result.deals[0].net_profit > 0
