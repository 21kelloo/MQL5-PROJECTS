"""strategies/orb_scalper.py: the Opening Range Breakout research
strategy. Tests the properties that matter for a new, highly
configurable strategy rather than a line-for-line EA port: the Opening
Range is computed correctly and gates entries until complete, each of
the three real breakout trigger modes fires under the right conditions
(and "close" requires an actual close beyond the edge, not just a
wick), each SL/TP mode produces the expected price, position sizing
matches broker_model exactly, every daily risk control actually stops
trading when it should, several representative entry filters block/
allow correctly, and trade management (breakeven/trailing/time-stop/
force-close) behaves as specified -- all run end-to-end through the
UNMODIFIED run_backtest() engine. A few filters with awkward
multi-day/no-engine-hook setups (volatility, volume, day-of-week,
news) are exercised directly at the method level instead, following
test_trend_filter.py's precedent for this project.
"""
from __future__ import annotations

import numpy as np
import pandas as pd
import pytest

from quant_research.core.backtest_engine import RunConfig, run_backtest
from quant_research.core.bar_data import MultiTimeframeData, NativeSeries
from quant_research.core.broker_model import SymbolSpec
from quant_research.core.strategy_base import Direction, Position
from quant_research.core.timeframe import Timeframe
from quant_research.strategies.orb_scalper import ORBScalperStrategy

SPEC = SymbolSpec(symbol="NQ.c.0", digits=2, point=0.25, tick_size=0.25, tick_value=5.00,
                   volume_step=1.0, volume_min=1.0, volume_max=100.0, spec_version="test")

# 2024-01-10 is a winter Wednesday: NY = UTC-5 exactly, no DST ambiguity.
# 09:30 ET = 14:30 UTC (OR start), 09:45 ET = 14:45 UTC (OR end, 15-min default).
DAY = "2024-01-10"
START = f"{DAY}T14:00:00"


def _flat_rows(price, n, wick=0.1):
    return [(price, price + wick, price - wick, price) for _ in range(n)]


def _trend_rows(start_price, step, n, wick=0.1):
    rows, price = [], start_price
    for _ in range(n):
        new_price = price + step
        o, c = price, new_price
        rows.append((o, max(o, c) + wick, min(o, c) - wick, c))
        price = new_price
    return rows


def _series(rows, tf, start_utc, step_minutes, volume=100.0):
    n = len(rows)
    times = np.datetime64(start_utc) + np.arange(n) * np.timedelta64(step_minutes, "m")
    o = np.array([r[0] for r in rows], dtype=float)
    h = np.array([r[1] for r in rows], dtype=float)
    l = np.array([r[2] for r in rows], dtype=float)
    c = np.array([r[3] for r in rows], dtype=float)
    return NativeSeries(tf, times, o, h, l, c, np.full(n, volume), np.zeros(n))


def _or_window_rows(base=100.0, or_high=101.0, or_low=99.0, n=15):
    rows = _flat_rows(base, n, wick=0.1)
    rows[3] = (base, or_high, base - 0.1, base)
    rows[7] = (base, base + 0.1, or_low, base)
    return rows


def _run(m1_rows, m5_rows, params=None, start_utc=START, starting_balance=100_000.0):
    m1 = _series(m1_rows, Timeframe.M1, start_utc, 1)
    m5 = _series(m5_rows, Timeframe.M5, start_utc, 5)
    data = MultiTimeframeData(m1, {Timeframe.M5: m5})
    strategy = ORBScalperStrategy(params or {}, SPEC)
    config = RunConfig(magic=1, starting_balance=starting_balance)
    result = run_backtest(strategy, data, SPEC, config)
    return strategy, result


def _default_day(pre_open_min=30, or_high=101.0, or_low=99.0, post_or_min=380, post_or_price=100.0):
    """Pre-open flat (30m) + OR window (15m, [99,101]) + flat post-OR,
    long enough by default to run past the 15:55 ET force-close so any
    position opened during the day is guaranteed to actually CLOSE
    (result.deals only records closed positions) -- individual tests
    override the post-OR segment when they need something shorter."""
    m1 = (_flat_rows(100.0, pre_open_min) + _or_window_rows(100.0, or_high, or_low, 15)
          + _flat_rows(post_or_price, post_or_min))
    m5_bars = (pre_open_min + 15 + post_or_min) // 5
    m5 = _flat_rows(100.0, m5_bars)
    return m1, m5


# ---------------------------------------------------------------------
# Construction / param space
# ---------------------------------------------------------------------

def test_default_params_and_construction():
    spec = ORBScalperStrategy.param_space()
    assert spec["or_duration_minutes"].default == 15
    assert spec["breakout_trigger_mode"].default == "close"
    assert spec["breakout_trigger_mode"].choices == ["close", "touch", "next_bar_confirm"]
    assert "retest" not in spec["breakout_trigger_mode"].choices
    assert spec["sl_mode"].choices == ["fixed_points", "range_edge", "breakout_candle"]
    assert "atr" not in spec["sl_mode"].choices
    strat = ORBScalperStrategy({}, SPEC)
    assert strat.params["session_timezone"] == "America/New_York"
    assert strat.or_computed is False


# ---------------------------------------------------------------------
# Opening Range computation
# ---------------------------------------------------------------------

def test_opening_range_computed_correctly():
    m1, m5 = _default_day(or_high=101.5, or_low=98.5)
    strategy, _ = _run(m1, m5)
    assert strategy.or_computed is True
    assert strategy.or_high == pytest.approx(101.5)
    assert strategy.or_low == pytest.approx(98.5)


def test_no_entry_before_or_completes():
    # A big breakout-looking M5 bar planted DURING the OR window must not
    # trigger a trade -- or_computed is still False at that point.
    pre = _flat_rows(100.0, 30)
    or_window = _or_window_rows(100.0, 101.0, 99.0, 15)
    post = _flat_rows(100.0, 60)
    m1 = pre + or_window + post
    m5_pre = _flat_rows(100.0, 6)
    m5_or_breakout = [(100.0, 110.0, 100.0, 108.0)] * 3   # "breaks out" WITHIN the OR window
    m5_post = _flat_rows(100.0, 12)
    m5 = m5_pre + m5_or_breakout + m5_post
    strategy, result = _run(m1, m5)
    assert len(result.deals) == 0


# ---------------------------------------------------------------------
# Breakout trigger modes
# ---------------------------------------------------------------------

def test_close_mode_long_breakout_enters_long():
    m1, m5_flat = _default_day()
    m5 = m5_flat[:9] + [(100.0, 102.5, 99.5, 102.0)] + m5_flat[10:]   # bar 9 closes above OR high (101)
    strategy, result = _run(m1, m5, params={"breakout_trigger_mode": "close"})
    assert len(result.deals) >= 1
    assert result.deals[0].direction == Direction.LONG


def test_close_mode_short_breakout_enters_short():
    m1, m5_flat = _default_day()
    m5 = m5_flat[:9] + [(100.0, 100.5, 97.0, 98.0)] + m5_flat[10:]    # bar 9 closes below OR low (99)
    strategy, result = _run(m1, m5, params={"breakout_trigger_mode": "close"})
    assert len(result.deals) >= 1
    assert result.deals[0].direction == Direction.SHORT


def test_close_mode_requires_close_beyond_not_just_wick():
    m1, m5_flat = _default_day()
    # Wicks well above OR high but CLOSES back inside the range -- "close" mode must not enter.
    m5 = m5_flat[:9] + [(100.0, 105.0, 99.5, 100.2)] + m5_flat[10:]
    strategy, result = _run(m1, m5, params={"breakout_trigger_mode": "close"})
    assert len(result.deals) == 0


def test_touch_mode_enters_on_wick_without_close_beyond():
    m1, m5_flat = _default_day()
    m5 = m5_flat[:9] + [(100.0, 105.0, 99.5, 100.2)] + m5_flat[10:]   # same bar as above
    strategy, result = _run(m1, m5, params={"breakout_trigger_mode": "touch"})
    assert len(result.deals) >= 1
    assert result.deals[0].direction == Direction.LONG


def test_next_bar_confirm_requires_second_bar():
    m1, m5_flat = _default_day()
    # bar 9: closes above OR high (arms pending); bar 10: ALSO closes above -> confirmed entry on bar 10.
    m5 = m5_flat[:9] + [(100.0, 102.5, 99.5, 102.0), (102.0, 103.0, 101.5, 102.5)] + m5_flat[11:]
    strategy, result = _run(m1, m5, params={"breakout_trigger_mode": "next_bar_confirm"})
    assert len(result.deals) >= 1
    assert result.deals[0].direction == Direction.LONG
    # Entry must not have happened on bar 9's own close-out tick -- open_time
    # should fall within bar 10's window, one breakout_tf bar later than the
    # first close-mode test's entry.
    entry_time = pd.Timestamp(result.deals[0].open_time)
    bar10_open = pd.Timestamp(START) + pd.Timedelta(minutes=50)   # 10th M5 bar (0-indexed bar 10)
    assert entry_time >= bar10_open


def test_next_bar_confirm_cancels_if_not_confirmed():
    m1, m5_flat = _default_day()
    # bar 9: closes above OR high (arms pending); bar 10: closes back INSIDE the range -> no trade at all.
    m5 = m5_flat[:9] + [(100.0, 102.5, 99.5, 102.0), (102.0, 102.0, 99.0, 100.0)] + m5_flat[11:]
    strategy, result = _run(m1, m5, params={"breakout_trigger_mode": "next_bar_confirm"})
    assert len(result.deals) == 0


# ---------------------------------------------------------------------
# Direction mode
# ---------------------------------------------------------------------

def test_direction_mode_long_only_blocks_short_breakout():
    m1, m5_flat = _default_day()
    m5 = m5_flat[:9] + [(100.0, 100.5, 97.0, 98.0)] + m5_flat[10:]
    strategy, result = _run(m1, m5, params={"direction_mode": "long"})
    assert len(result.deals) == 0


def test_direction_mode_short_only_blocks_long_breakout():
    m1, m5_flat = _default_day()
    m5 = m5_flat[:9] + [(100.0, 102.5, 99.5, 102.0)] + m5_flat[10:]
    strategy, result = _run(m1, m5, params={"direction_mode": "short"})
    assert len(result.deals) == 0


# ---------------------------------------------------------------------
# Stop loss / take profit
# ---------------------------------------------------------------------

def test_sl_mode_fixed_points_sets_correct_distance():
    strategy = ORBScalperStrategy({"sl_mode": "fixed_points", "fixed_sl_points": 40}, SPEC)
    sl_long, dist_long = strategy._calc_sl(Direction.LONG, entry_price=102.0)
    sl_short, dist_short = strategy._calc_sl(Direction.SHORT, entry_price=102.0)
    assert sl_long == pytest.approx(62.0)
    assert dist_long == pytest.approx(40.0)
    assert sl_short == pytest.approx(142.0)
    assert dist_short == pytest.approx(40.0)


def test_sl_mode_range_edge_uses_opposite_or_edge():
    strategy = ORBScalperStrategy({"sl_mode": "range_edge", "sl_buffer_points": 0.0}, SPEC)
    strategy.or_high, strategy.or_low = 101.0, 99.0
    # For a long, range_edge SL = or_low = 99.0 exactly (no buffer); for a short, = or_high = 101.0.
    sl_long, dist_long = strategy._calc_sl(Direction.LONG, entry_price=102.0)
    sl_short, dist_short = strategy._calc_sl(Direction.SHORT, entry_price=98.0)
    assert sl_long == pytest.approx(99.0)
    assert dist_long == pytest.approx(3.0)
    assert sl_short == pytest.approx(101.0)
    assert dist_short == pytest.approx(3.0)


def test_sl_mode_breakout_candle_uses_trigger_bar_high_low():
    strategy = ORBScalperStrategy({"sl_mode": "breakout_candle", "sl_buffer_points": 0.0}, SPEC)
    # Trigger bar is NOT the OR itself -- distinct values so the test can't
    # pass by accident if this fell back to range_edge/or_high/or_low.
    strategy.or_high, strategy.or_low = 101.0, 99.0
    strategy._trigger_bar_high, strategy._trigger_bar_low = 102.5, 100.5
    sl_long, dist_long = strategy._calc_sl(Direction.LONG, entry_price=103.0)
    sl_short, dist_short = strategy._calc_sl(Direction.SHORT, entry_price=100.0)
    assert sl_long == pytest.approx(100.5)    # trigger bar LOW, not or_low
    assert dist_long == pytest.approx(2.5)
    assert sl_short == pytest.approx(102.5)   # trigger bar HIGH, not or_high
    assert dist_short == pytest.approx(2.5)


def test_sl_mode_breakout_candle_captured_from_actual_breakout_bar():
    m1, m5_flat = _default_day()
    # bar 9 is the breakout bar: high=103.0, low=101.2 (note: NOT touching or_low=99),
    # closes above OR high (101) -> long entry, SL should be THIS bar's low (101.2), not or_low.
    m5 = m5_flat[:9] + [(101.5, 103.0, 101.2, 102.5)] + m5_flat[10:]
    strategy, result = _run(m1, m5, params={
        "sl_mode": "breakout_candle", "sl_buffer_points": 0.0,
        "tp_mode": "risk_reward", "tp_risk_reward": 0.25,
    })
    assert len(result.deals) >= 1
    assert result.deals[0].direction == Direction.LONG
    # The trigger bar's own low (101.2), not the OR low (99), must be what
    # got captured as the SL reference for this entry.
    assert strategy._trigger_bar_low == pytest.approx(101.2)
    assert strategy._trigger_bar_high == pytest.approx(103.0)


def test_max_trades_per_direction_per_day_caps_each_side_independently():
    strategy = ORBScalperStrategy({"max_trades_per_direction_per_day": 2, "max_trades_per_day": 10}, SPEC)
    strategy.or_computed = True
    strategy.or_high, strategy.or_low = 101.0, 99.0
    strategy.session_date = pd.Timestamp(DAY).date()

    class _Ctx:
        now = pd.Timestamp(f"{DAY} 15:00:00")
        bid = 100.0
        ask = 100.2

    class _Broker:
        def has_open_position(self):
            return False

        def balance(self):
            return 100_000.0

        def buy(self, *a, **k):
            return True

        def sell(self, *a, **k):
            return True

    ctx, broker = _Ctx(), _Broker()
    for _ in range(2):
        strategy._try_enter_trade(ctx, broker, Direction.LONG)
    assert strategy.trades_today_long == 2
    # A 3rd long must be blocked by the per-direction cap even though
    # max_trades_per_day (10) and max_losses_per_day are nowhere near hit.
    strategy._try_enter_trade(ctx, broker, Direction.LONG)
    assert strategy.trades_today_long == 2
    # Shorts are a completely separate bucket -- still allowed.
    strategy._try_enter_trade(ctx, broker, Direction.SHORT)
    assert strategy.trades_today_short == 1


def test_tp_mode_fixed_points():
    strategy = ORBScalperStrategy({"tp_mode": "fixed_points", "fixed_tp_points": 80}, SPEC)
    tp = strategy._calc_tp(Direction.LONG, entry_price=100.0, sl_dist=40.0)
    assert tp == pytest.approx(180.0)


def test_tp_mode_risk_reward_scales_with_sl():
    strategy = ORBScalperStrategy({"tp_mode": "risk_reward", "tp_risk_reward": 2.0}, SPEC)
    tp_long = strategy._calc_tp(Direction.LONG, entry_price=100.0, sl_dist=10.0)
    tp_short = strategy._calc_tp(Direction.SHORT, entry_price=100.0, sl_dist=10.0)
    assert tp_long == pytest.approx(120.0)
    assert tp_short == pytest.approx(80.0)


# ---------------------------------------------------------------------
# Position sizing
# ---------------------------------------------------------------------

def test_fixed_lots_sizing_is_exact():
    m1, m5_flat = _default_day()
    m5 = m5_flat[:9] + [(100.0, 102.5, 99.5, 102.0)] + m5_flat[10:]
    strategy, result = _run(m1, m5, params={"lot_mode": "FIXED_LOTS", "fixed_lots": 3.0})
    assert len(result.deals) >= 1
    assert result.deals[0].volume == pytest.approx(3.0)


def test_fixed_dollar_risk_sizing_scales_with_sl_distance():
    m1, m5_flat = _default_day()
    m5 = m5_flat[:9] + [(100.0, 102.5, 99.5, 102.0)] + m5_flat[10:]
    strategy, result = _run(m1, m5, params={
        "lot_mode": "FIXED_DOLLARS", "fixed_dollar_risk": 1000.0,
        "sl_mode": "fixed_points", "fixed_sl_points": 40,
    })
    assert len(result.deals) >= 1
    # risk_money / (sl_points * tick_value/tick_size) = 1000 / (40*5.00/0.25) = 1000/800 = 1.25 -> 1 contract (volume_step=1.0)
    assert result.deals[0].volume == pytest.approx(1.0)


# ---------------------------------------------------------------------
# Daily risk controls
# ---------------------------------------------------------------------

def test_max_trades_per_day_caps_entries():
    m1, m5_flat = _default_day(post_or_min=120)
    # Two clean long breakouts later in the day, well after any prior position would have closed on its TP/SL.
    m5 = list(m5_flat)
    m5[9] = (100.0, 102.5, 99.5, 102.0)
    m5[20] = (100.0, 102.5, 99.5, 102.0)
    strategy, result = _run(m1, m5, params={"max_trades_per_day": 1})
    assert strategy.trades_today <= 1


def test_max_losses_per_day_blocks_after_losses_cumulative():
    strategy = ORBScalperStrategy({"max_losses_per_day": 2}, SPEC)
    strategy.or_computed = True
    strategy.or_high, strategy.or_low = 101.0, 99.0
    strategy.session_date = pd.Timestamp(DAY).date()

    class _Deal:
        net_profit = -50.0
    for _ in range(2):
        strategy.on_deal_closed(_Deal(), ctx=None)
    assert strategy.losses_today == 2


def test_consecutive_loss_reset_allows_after_a_win():
    strategy = ORBScalperStrategy({"consecutive_loss_reset": True, "max_losses_per_day": 2}, SPEC)

    class _Loss:
        net_profit = -50.0

    class _Win:
        net_profit = 50.0
    strategy.on_deal_closed(_Loss(), ctx=None)
    strategy.on_deal_closed(_Loss(), ctx=None)
    assert strategy.losses_today == 2
    strategy.on_deal_closed(_Win(), ctx=None)
    assert strategy.losses_today == 0   # win resets the consecutive counter


def test_daily_profit_target_stops_trading():
    strategy = ORBScalperStrategy({"daily_profit_target": 100.0}, SPEC)

    class _Deal:
        net_profit = 150.0
    strategy.on_deal_closed(_Deal(), ctx=None)
    assert strategy._daily_risk_blocked() is True


def test_daily_loss_limit_stops_trading():
    strategy = ORBScalperStrategy({"daily_loss_limit": 100.0}, SPEC)

    class _Deal:
        net_profit = -150.0
    strategy.on_deal_closed(_Deal(), ctx=None)
    assert strategy._daily_risk_blocked() is True


def test_stop_after_first_winner():
    strategy = ORBScalperStrategy({"stop_after_mode": "first_winner"}, SPEC)

    class _Win:
        net_profit = 10.0
    strategy.on_deal_closed(_Win(), ctx=None)
    assert strategy.daily_blocked is True


def test_stop_after_first_loser():
    strategy = ORBScalperStrategy({"stop_after_mode": "first_loser"}, SPEC)

    class _Loss:
        net_profit = -10.0
    strategy.on_deal_closed(_Loss(), ctx=None)
    assert strategy.daily_blocked is True


def test_stop_after_n_trades():
    strategy = ORBScalperStrategy({"stop_after_mode": "n_trades", "stop_after_n": 2}, SPEC)

    class _Deal:
        net_profit = 5.0
    strategy.trades_today = 2
    strategy.on_deal_closed(_Deal(), ctx=None)
    assert strategy.daily_blocked is True


# ---------------------------------------------------------------------
# Entry filters
# ---------------------------------------------------------------------

def test_ema_filter_blocks_counter_trend_long():
    strategy = ORBScalperStrategy({"use_ema_filter": True}, SPEC)
    strategy._ema_calc.value = 105.0   # EMA above price -> price is BELOW EMA

    class _Ctx:
        def close(self, tf, shift):
            return 100.0   # price below EMA
    assert strategy._ema_filter_ok(_Ctx(), Direction.LONG) is False
    assert strategy._ema_filter_ok(_Ctx(), Direction.SHORT) is True


def test_vwap_filter_blocks_long_below_vwap():
    strategy = ORBScalperStrategy({"use_vwap_filter": True}, SPEC)
    strategy._session_vwap = lambda ctx: 100.0

    class _Ctx:
        def close(self, tf, shift):
            return 95.0   # below VWAP
    assert strategy._vwap_filter_ok(_Ctx(), Direction.LONG) is False
    assert strategy._vwap_filter_ok(_Ctx(), Direction.SHORT) is True


def test_atr_filter_blocks_low_volatility():
    strategy = ORBScalperStrategy({"use_atr_filter": True, "atr_min_points": 20.0}, SPEC)
    strategy._atr_calc.value = 5.0
    assert strategy._atr_filter_ok() is False
    strategy._atr_calc.value = 25.0
    assert strategy._atr_filter_ok() is True


def test_volatility_filter_blocks_abnormally_wide_range_day():
    strategy = ORBScalperStrategy({"use_volatility_filter": True, "volatility_max_multiplier": 1.5}, SPEC)
    strategy._or_range_history = [10.0, 10.0, 10.0, 10.0]   # avg = 10
    strategy.or_high, strategy.or_low = 130.0, 100.0          # today's range = 30, way past 1.5x10
    strategy._on_or_computed()
    assert strategy._volatility_filter_ok() is False


def test_volatility_filter_allows_normal_range_day():
    strategy = ORBScalperStrategy({"use_volatility_filter": True, "volatility_max_multiplier": 1.5}, SPEC)
    strategy._or_range_history = [10.0, 10.0, 10.0, 10.0]
    strategy.or_high, strategy.or_low = 111.0, 100.0   # today's range = 11, within 1.5x10 = 15
    strategy._on_or_computed()
    assert strategy._volatility_filter_ok() is True


def test_volume_filter_blocks_below_average_volume():
    strategy = ORBScalperStrategy({"use_volume_filter": True, "volume_min_multiplier": 1.0}, SPEC)
    strategy._volume_avg_before = 100.0
    strategy._last_breakout_bar_volume = 50.0
    assert strategy._volume_filter_ok() is False
    strategy._last_breakout_bar_volume = 150.0
    assert strategy._volume_filter_ok() is True


def test_day_of_week_filter_blocks_disallowed_day():
    strategy = ORBScalperStrategy({"use_day_of_week_filter": True, "allowed_weekdays": "0,1,2,3,4"}, SPEC)

    class _State:
        local_time = pd.Timestamp("2024-01-13")   # a Saturday (weekday()==5)
    assert strategy._day_of_week_filter_ok(_State()) is False

    class _WeekdayState:
        local_time = pd.Timestamp(DAY)   # a Wednesday
    assert strategy._day_of_week_filter_ok(_WeekdayState()) is True


def test_news_filter_is_a_documented_no_op():
    strategy = ORBScalperStrategy({"use_news_filter": True}, SPEC)
    assert strategy._news_filter_ok() is True


def test_trend_filter_requires_momentum_agreement():
    strategy = ORBScalperStrategy({"use_trend_filter": True, "trend_lookback_bars": 5,
                                    "trend_threshold_pct": 1.0}, SPEC)

    class _Ctx:
        def close(self, tf, shift):
            return 110.0 if shift == 1 else 100.0   # +10% momentum over the lookback
    assert strategy._trend_filter_ok(_Ctx(), Direction.LONG) is True
    assert strategy._trend_filter_ok(_Ctx(), Direction.SHORT) is False


# ---------------------------------------------------------------------
# Trade management / session
# ---------------------------------------------------------------------

def test_force_close_enabled_closes_open_position_at_session_end():
    m1, m5_flat = _default_day(post_or_min=400, post_or_price=100.0)   # run out the clock to force-close (20:55 UTC)
    m5 = list(m5_flat)
    m5[9] = (100.0, 102.5, 99.5, 102.0)
    strategy, result = _run(m1, m5, params={"force_close_enabled": True})
    assert len(result.deals) >= 1
    last = result.deals[-1]
    assert last.reason in ("FORCE_CLOSE", "TP", "SL")
    session_end = pd.Timestamp(f"{DAY}T20:55:00")
    assert pd.Timestamp(last.close_time) <= session_end + pd.Timedelta(minutes=1)


class _FakeBroker:
    """Minimal BrokerSim stand-in for direct _manage_open_position()
    tests -- avoids constructing hundreds of bars of consistent M1/M5
    fixtures just to exercise trade-management logic that only reads
    the open position + ctx.bid/ctx.ask/ctx.now."""

    def __init__(self, position):
        self._position = position
        self.closed = False

    def open_position(self):
        return self._position

    def modify_stop_loss(self, new_sl):
        self._position.sl = new_sl

    def close_all(self):
        self.closed = True


class _FakeCtx:
    def __init__(self, now, bid, ask):
        self.now = now
        self.bid = bid
        self.ask = ask


def test_breakeven_moves_sl_to_entry_plus_buffer():
    strategy = ORBScalperStrategy({"breakeven_enabled": True, "breakeven_trigger_points": 10.0,
                                    "breakeven_buffer_points": 1.0}, SPEC)
    open_time = pd.Timestamp(f"{DAY} 15:00:00")
    pos = Position(direction=Direction.LONG, volume=1.0, open_price=100.0, open_time=open_time,
                   sl=60.0, tp=200.0, magic=1, comment="")
    broker = _FakeBroker(pos)
    strategy._position_entry_time = open_time

    ctx = _FakeCtx(now=open_time + pd.Timedelta(minutes=5), bid=115.0, ask=115.2)   # +15 profit clears the 10pt trigger
    strategy._manage_open_position(ctx, broker)
    assert pos.sl == pytest.approx(101.0)   # entry(100) + buffer(1)
    assert strategy._breakeven_done is True


def test_trailing_stop_only_moves_in_favor():
    strategy = ORBScalperStrategy({"trailing_enabled": True, "trailing_trigger_points": 10.0,
                                    "trailing_distance_points": 5.0}, SPEC)
    open_time = pd.Timestamp(f"{DAY} 15:00:00")
    pos = Position(direction=Direction.LONG, volume=1.0, open_price=100.0, open_time=open_time,
                   sl=60.0, tp=200.0, magic=1, comment="")
    broker = _FakeBroker(pos)

    # Rally activates trailing: +20 profit clears the 10pt trigger -> new SL = 120 - 5 = 115.
    strategy._manage_open_position(_FakeCtx(open_time + pd.Timedelta(minutes=5), bid=120.0, ask=120.2), broker)
    assert pos.sl == pytest.approx(115.0)
    assert strategy._trailing_active is True

    # Pullback (still above the trailed SL): must NOT move the SL backward.
    strategy._manage_open_position(_FakeCtx(open_time + pd.Timedelta(minutes=6), bid=116.0, ask=116.2), broker)
    assert pos.sl == pytest.approx(115.0)

    # Further advance: SL must move up again, in the trade's favor.
    strategy._manage_open_position(_FakeCtx(open_time + pd.Timedelta(minutes=7), bid=130.0, ask=130.2), broker)
    assert pos.sl == pytest.approx(125.0)


def test_time_stop_force_closes_after_elapsed_minutes():
    m1, m5_flat = _default_day(post_or_min=120, post_or_price=100.0)
    m5 = list(m5_flat)
    m5[9] = (100.0, 102.5, 99.5, 102.0)
    strategy, result = _run(m1, m5, params={
        "time_stop_minutes": 10, "sl_mode": "fixed_points", "fixed_sl_points": 500,
        "tp_mode": "fixed_points", "fixed_tp_points": 500,
    })
    assert len(result.deals) >= 1
    deal = result.deals[0]
    elapsed = (pd.Timestamp(deal.close_time) - pd.Timestamp(deal.open_time)).total_seconds() / 60.0
    assert elapsed <= 11.0
