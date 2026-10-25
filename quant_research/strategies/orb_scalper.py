"""Opening Range Breakout (ORB) research strategy.

Unlike nas100_vwap_pullback.py and vwap_holygrail.py, this is NOT a
line-for-line port of a single compiled EA -- it's a new, fully
configurable research strategy inspired by (and validated for realism
against) two existing MQL5 reference EAs in ORB/ (ORB_Scalper_v2.mq5
and "Fabio V2.3mq5.mq5"), reusing every applicable piece of this
project's existing framework (session handling, broker/lot-sizing
model, ATR/EMA indicators, backtest engine) rather than reinventing any
of it. See each reference EA for the concrete patterns this design
draws on: ComputeOpeningRange/DetectTrigger (both), CalcSlTp/CalcLotSize
(both), ReapplyStopsFromFill (both -- here handled for free, since the
engine's fill model already gives entry orders their true simulated
fill price rather than the signal-bar price), ManageTrailingStop
(both), VwapFilterOk/RollingAvgRange adaptive filter (Fabio).

Session/DST handling: ALWAYS uses core/session.py's zoneinfo-based
SessionConfig/SessionClock (never the nas100 EA's broker-clock DST
approximation) -- there is no live MT5 EA counterpart to preserve
parity with here, and the strategy's own OR-window arithmetic needs a
timezone-correct local wall-clock in the first place.

Data: designed to run against a single locally-cached Databento M1
series with M5/M15/M30 resampled from it locally at zero extra
provider cost (bar_data.resample_native_series) -- see
required_timeframes below, which lists all three so any of them can be
selected at runtime via the `breakout_timeframe` param without a
separate data pull.

Three features were explicitly scoped by the spec as architecture-only
/ not yet implemented, and are deliberately NOT built here (rather than
half-built): an ATR-based stop-loss mode, a "retest" breakout trigger
mode, and partial take-profits. Each is called out at its natural
location below with what would be needed to add it later (an ATR SL is
trivial to add given WilderATR is already wired in for the ATR filter;
retest needs another pending-state machine similar to
next_bar_confirm's; partial TP needs a BrokerSim.close_partial()
capability the engine does not have yet, analogous to how
modify_stop_loss() was added additively for trailing stops).

2026-08-18: added sl_mode="breakout_candle" (SL anchored to the actual
breakout/confirmation bar's own high/low, distinct from "range_edge"
which anchors to the OR boundary) and max_trades_per_direction_per_day
(an independent per-side daily cap layered on top of the existing
shared max_trades_per_day), for a "tight-SL / small-TP, capped
breakouts per side" ORB variant explored alongside the finalized
Trial 39/16/6 configs. TP=0.25x SL needs no new code -- it's just
tp_mode="risk_reward" with tp_risk_reward=0.25.
"""
from __future__ import annotations

from typing import ClassVar, Optional

import numpy as np

from quant_research.core.broker_model import LotMode, calc_lot_size, points_to_price
from quant_research.core.indicators import EMA, WilderATR
from quant_research.core.session import SessionClock, SessionConfig, session_open_utc
from quant_research.core.strategy_base import (
    BrokerSim, Deal, Direction, MarketContext, ParamSpec, StrategyBase,
)
from quant_research.core.timeframe import Timeframe


class ORBScalperStrategy(StrategyBase):
    required_timeframes: ClassVar[list[Timeframe]] = [Timeframe.M5, Timeframe.M15, Timeframe.M30]
    bar_close_priority: ClassVar[list[Timeframe]] = [Timeframe.M5, Timeframe.M15, Timeframe.M30]

    def __init__(self, params: dict, symbol_spec):
        defaults = {k: v.default for k, v in self.param_space().items()}
        merged = {**defaults, **(params or {})}
        if isinstance(merged.get("lot_mode"), str):
            merged["lot_mode"] = LotMode(merged["lot_mode"])
        super().__init__(merged, symbol_spec)

        self._session_config = SessionConfig(
            timezone=self.params["session_timezone"],
            market_open=self.params["or_start_time"],
            no_trade_before=self.params["or_start_time"],   # overridden dynamically; see _is_entry_allowed
            last_entry=self.params["last_entry_time"],
            force_close=self.params["force_close_time"],
        )
        self._session_clock = SessionClock(self._session_config)
        self._session_snapshot_cache_time = None
        self._session_snapshot_cache_value = None

        # -- per-day state --
        self.session_date = None
        self.or_high: Optional[float] = None
        self.or_low: Optional[float] = None
        self.or_computed: bool = False
        self.trades_today: int = 0
        self.losses_today: int = 0
        self.daily_realized_pnl: float = 0.0
        self.daily_blocked: bool = False
        self._pending: Optional[tuple] = None   # (direction, bar_time), next_bar_confirm mode only
        self._volatility_blocked_today: bool = False

        # -- multi-day rolling state (NOT reset daily) --
        self._or_range_history: list[float] = []
        self._volume_history: list[float] = []
        self._volume_avg_before: Optional[float] = None
        self._last_breakout_bar_volume: Optional[float] = None

        # -- open-position management state --
        self._position_entry_time = None
        self._position_entry_price: Optional[float] = None
        self._breakeven_done: bool = False
        self._trailing_active: bool = False

        # -- per-direction daily trade counts (sl_mode="breakout_candle"
        # variant's "N max breakouts per direction" control; see
        # max_trades_per_direction_per_day in param_space) --
        self.trades_today_long: int = 0
        self.trades_today_short: int = 0

        # -- the breakout/confirmation bar's own high/low, captured at the
        # instant a trigger fires, for sl_mode="breakout_candle" --
        self._trigger_bar_high: Optional[float] = None
        self._trigger_bar_low: Optional[float] = None

        self._ema_calc = EMA(int(self.params["ema_period"]))
        self._atr_calc = WilderATR(int(self.params["atr_period"]))

    # -------------------------------------------------------------
    # Session snapshot (memoized per ctx.now -- on_clock_tick calls
    # this multiple times per bar; see nas100_vwap_pullback.py's
    # identical rationale for this cache).
    # -------------------------------------------------------------
    def _session_snapshot(self, ctx: MarketContext):
        if self._session_snapshot_cache_time == ctx.now:
            return self._session_snapshot_cache_value
        state = self._session_clock.update(ctx.now)
        self._session_snapshot_cache_time = ctx.now
        self._session_snapshot_cache_value = state
        return state

    def _breakout_tf(self) -> Timeframe:
        return Timeframe(self.params["breakout_timeframe"])

    # -------------------------------------------------------------
    # Daily reset -- mirrors ResetIfNewDay() (Fabio) / PerformDailyReset()
    # (nas100), fired once local time crosses today's OR start.
    # -------------------------------------------------------------
    def _check_daily_reset(self, ctx: MarketContext) -> None:
        state = self._session_snapshot(ctx)
        today = state.local_time.date()
        if today != self.session_date and state.is_after_open:
            self._perform_daily_reset(today)

    def _perform_daily_reset(self, today) -> None:
        self.session_date = today
        self.or_high = None
        self.or_low = None
        self.or_computed = False
        self.trades_today = 0
        self.losses_today = 0
        self.daily_realized_pnl = 0.0
        self.daily_blocked = False
        self.trades_today_long = 0
        self.trades_today_short = 0
        self._pending = None
        self._volatility_blocked_today = False
        # _or_range_history / _volume_history intentionally NOT reset here:
        # multi-day rolling windows for the volatility/volume filters.

    # -------------------------------------------------------------
    # Opening Range -- built incrementally from the base M1 clock
    # (not the breakout timeframe) so its high/low are exact regardless
    # of or_duration_minutes' relationship to breakout_timeframe, and
    # regardless of which breakout_timeframe is selected.
    # -------------------------------------------------------------
    def _accumulate_opening_range(self, ctx: MarketContext) -> None:
        state = self._session_snapshot(ctx)
        if not state.is_after_open:
            return
        or_end_min = state.market_open_min + int(self.params["or_duration_minutes"])
        if state.minutes_of_day < or_end_min:
            clock_tf = ctx.clock_tf
            h, l = ctx.high(clock_tf, 1), ctx.low(clock_tf, 1)
            if h is not None and l is not None:
                self.or_high = h if self.or_high is None else max(self.or_high, h)
                self.or_low = l if self.or_low is None else min(self.or_low, l)
        elif not self.or_computed and self.or_high is not None and self.or_low is not None:
            self._on_or_computed()

    def _on_or_computed(self) -> None:
        self.or_computed = True
        today_range = self.or_high - self.or_low
        lookback = int(self.params["volatility_lookback_days"])
        hist = self._or_range_history[-lookback:] if lookback > 0 else self._or_range_history
        avg = (sum(hist) / len(hist)) if hist else 0.0
        # Compare against the average of PRIOR days only, then append --
        # matches Fabio's RollingAvgRange-then-PushRangeHistory ordering,
        # so today's own range never self-compares.
        self._volatility_blocked_today = (
            self.params["use_volatility_filter"] and avg > 0
            and today_range > avg * self.params["volatility_max_multiplier"]
        )
        self._or_range_history.append(today_range)

    # -------------------------------------------------------------
    # Rolling filter state (EMA/ATR/volume), ticked once per breakout_tf
    # bar close regardless of OR/entry state, so filters are warmed up
    # by the time the OR window completes.
    # -------------------------------------------------------------
    def _update_rolling_filters(self, ctx: MarketContext, btf: Timeframe) -> None:
        h, l, c, v = ctx.high(btf, 1), ctx.low(btf, 1), ctx.close(btf, 1), ctx.volume(btf, 1)
        if c is None or h is None or l is None:
            return
        self._ema_calc.update(c)
        self._atr_calc.update(h, l, c)
        if v is not None:
            # Captured BEFORE appending the current bar, so the volume
            # filter compares this bar against the PRIOR average, not an
            # average that already includes the sample being tested.
            self._volume_avg_before = (
                sum(self._volume_history) / len(self._volume_history) if self._volume_history else None
            )
            self._last_breakout_bar_volume = v
            self._volume_history.append(v)
            maxlen = int(self.params["volume_lookback_bars"])
            if len(self._volume_history) > maxlen:
                self._volume_history.pop(0)
        else:
            self._volume_avg_before = None

    # -------------------------------------------------------------
    # Entry filters -- each independently toggleable, default OFF.
    # -------------------------------------------------------------
    def _trend_filter_ok(self, ctx: MarketContext, direction: Direction) -> bool:
        if not self.params["use_trend_filter"]:
            return True
        btf = self._breakout_tf()
        lookback = int(self.params["trend_lookback_bars"])
        c1, cN = ctx.close(btf, 1), ctx.close(btf, 1 + lookback)
        if c1 is None or cN is None or cN == 0:
            return True
        pct = (c1 - cN) / cN * 100.0
        if direction == Direction.LONG:
            return pct >= self.params["trend_threshold_pct"]
        return pct <= -self.params["trend_threshold_pct"]

    def _ema_filter_ok(self, ctx: MarketContext, direction: Direction) -> bool:
        if not self.params["use_ema_filter"]:
            return True
        ema = self._ema_calc.value
        c1 = ctx.close(self._breakout_tf(), 1)
        if ema is None or c1 is None:
            return True
        return c1 > ema if direction == Direction.LONG else c1 < ema

    def _session_vwap(self, ctx: MarketContext) -> Optional[float]:
        session_open = session_open_utc(self._session_snapshot(ctx).local_time.date(), self._session_config)
        bars = ctx.bars_since(self._breakout_tf(), session_open.to_datetime64())
        if len(bars["time"]) == 0:
            return None
        tp = (bars["high"] + bars["low"] + bars["close"]) / 3.0
        vol = np.where(bars["volume"] > 0, bars["volume"], 1.0)
        sum_v = float(vol.sum())
        return float((tp * vol).sum() / sum_v) if sum_v > 0 else None

    def _vwap_filter_ok(self, ctx: MarketContext, direction: Direction) -> bool:
        if not self.params["use_vwap_filter"]:
            return True
        v = self._session_vwap(ctx)
        ref = ctx.close(self._breakout_tf(), 1)
        if v is None or ref is None:
            return True
        return ref > v if direction == Direction.LONG else ref < v

    def _atr_filter_ok(self) -> bool:
        if not self.params["use_atr_filter"]:
            return True
        atr = self._atr_calc.value
        if atr is None:
            return True
        return atr >= self.params["atr_min_points"]

    def _volatility_filter_ok(self) -> bool:
        if not self.params["use_volatility_filter"]:
            return True
        return not self._volatility_blocked_today

    def _volume_filter_ok(self) -> bool:
        if not self.params["use_volume_filter"]:
            return True
        if self._last_breakout_bar_volume is None or not self._volume_avg_before:
            return True
        return self._last_breakout_bar_volume >= self._volume_avg_before * self.params["volume_min_multiplier"]

    def _day_of_week_filter_ok(self, state) -> bool:
        if not self.params["use_day_of_week_filter"]:
            return True
        allowed = {int(x) for x in str(self.params["allowed_weekdays"]).split(",") if x.strip() != ""}
        return state.local_time.weekday() in allowed

    def _news_filter_ok(self) -> bool:
        # Reserved integration point for a future economic-calendar/news
        # feed. No news data source is wired into this framework yet, so
        # this always passes regardless of use_news_filter -- an honest
        # no-op, not a silently-broken filter.
        return True

    # -------------------------------------------------------------
    # Breakout detection + trigger-mode state machine -- ports
    # DetectBreakout()/DetectTrigger() (both reference EAs), generalized
    # into three selectable modes. "retest" is a reserved, NOT-YET-
    # IMPLEMENTED fourth mode -- deliberately excluded from
    # breakout_trigger_mode's choices (see module docstring) rather than
    # silently mapped onto one of the three real modes.
    # -------------------------------------------------------------
    def _process_breakout_bar_close(self, ctx: MarketContext, broker: BrokerSim) -> None:
        btf = self._breakout_tf()
        self._update_rolling_filters(ctx, btf)

        if not self.or_computed or broker.has_open_position():
            return

        mode = self.params["breakout_trigger_mode"]
        beyond = points_to_price(self.params["breakout_beyond_points"], self.symbol_spec)

        if mode == "next_bar_confirm" and self._pending is not None:
            direction, _armed_time = self._pending
            self._pending = None
            close1, high1c, low1c = ctx.close(btf, 1), ctx.high(btf, 1), ctx.low(btf, 1)
            if close1 is None:
                return
            self._trigger_bar_high, self._trigger_bar_low = high1c, low1c
            if direction == Direction.LONG and close1 > (self.or_high + beyond):
                self._try_enter_trade(ctx, broker, Direction.LONG)
            elif direction == Direction.SHORT and close1 < (self.or_low - beyond):
                self._try_enter_trade(ctx, broker, Direction.SHORT)
            return

        close1, high1, low1 = ctx.close(btf, 1), ctx.high(btf, 1), ctx.low(btf, 1)
        if close1 is None or high1 is None or low1 is None:
            return

        if mode == "touch":
            # Intrabar wick beyond the OR edge -- evaluated once per
            # breakout_tf bar close (this framework's M1 clock is not a
            # true tick simulation), so this is the CLOSED bar's high/low,
            # not a live intrabar trigger. Documented approximation,
            # consistent with the rest of this project's M1-clock design.
            long_break = high1 > (self.or_high + beyond)
            short_break = low1 < (self.or_low - beyond)
        else:   # "close" and the initial arm-check for "next_bar_confirm"
            long_break = close1 > (self.or_high + beyond)
            short_break = close1 < (self.or_low - beyond)

        direction = None
        if long_break and not short_break:
            direction = Direction.LONG
        elif short_break and not long_break:
            direction = Direction.SHORT
        if direction is None:
            return

        if mode == "next_bar_confirm":
            self._pending = (direction, ctx.bar_time(btf, 1))
            return

        self._trigger_bar_high, self._trigger_bar_low = high1, low1
        self._try_enter_trade(ctx, broker, direction)

    # -------------------------------------------------------------
    # Stop-loss / take-profit -- ports CalcSlTp() (both EAs).
    # sl_mode="atr" is a reserved, NOT-YET-IMPLEMENTED choice (see
    # module docstring); only "fixed_points" and "range_edge" are real.
    # tp_mode has no partial-exit option for the same reason.
    # -------------------------------------------------------------
    def _calc_sl(self, direction: Direction, entry_price: float) -> tuple[Optional[float], Optional[float]]:
        mode = self.params["sl_mode"]
        if mode == "range_edge":
            if self.or_high is None or self.or_low is None:
                return None, None
            buf = points_to_price(self.params["sl_buffer_points"], self.symbol_spec)
            sl_price = (self.or_low - buf) if direction == Direction.LONG else (self.or_high + buf)
        elif mode == "breakout_candle":
            # SL anchored to the breakout/confirmation bar's OWN high/low
            # (captured in _process_breakout_bar_close at the instant the
            # trigger fired), NOT the OR edge -- a distinct, tighter
            # reference than "range_edge" whenever the breakout bar closes
            # beyond the OR by any real margin.
            if self._trigger_bar_high is None or self._trigger_bar_low is None:
                return None, None
            buf = points_to_price(self.params["sl_buffer_points"], self.symbol_spec)
            sl_price = (self._trigger_bar_low - buf) if direction == Direction.LONG else (self._trigger_bar_high + buf)
        else:   # "fixed_points"
            dist = points_to_price(self.params["fixed_sl_points"], self.symbol_spec)
            sl_price = (entry_price - dist) if direction == Direction.LONG else (entry_price + dist)
        sl_dist = abs(entry_price - sl_price)
        if sl_dist <= 0:
            return None, None
        return sl_price, sl_dist

    def _calc_tp(self, direction: Direction, entry_price: float, sl_dist: float) -> float:
        if self.params["tp_mode"] == "risk_reward":
            tp_dist = sl_dist * self.params["tp_risk_reward"]
        else:   # "fixed_points"
            tp_dist = points_to_price(self.params["fixed_tp_points"], self.symbol_spec)
        return (entry_price + tp_dist) if direction == Direction.LONG else (entry_price - tp_dist)

    # -------------------------------------------------------------
    # Entry gating + execution -- ports IsEntryAllowed()/TryEnterTrade()
    # (nas100) and OpenTrade()'s guard chain (Fabio).
    # -------------------------------------------------------------
    def _daily_risk_blocked(self) -> bool:
        if self.daily_blocked:
            return True
        target = self.params["daily_profit_target"]
        if target > 0 and self.daily_realized_pnl >= target:
            return True
        limit = self.params["daily_loss_limit"]
        if limit > 0 and self.daily_realized_pnl <= -limit:
            return True
        return False

    def _is_entry_allowed(self, ctx: MarketContext, broker: BrokerSim, direction: Direction) -> bool:
        if broker.has_open_position():
            return False
        if not self.or_computed or self.or_high is None or self.or_low is None:
            return False

        state = self._session_snapshot(ctx)
        or_end_min = state.market_open_min + int(self.params["or_duration_minutes"])
        if state.minutes_of_day < or_end_min or state.minutes_of_day >= state.last_entry_min:
            return False

        if self.trades_today >= self.params["max_trades_per_day"]:
            return False
        if self.losses_today >= self.params["max_losses_per_day"]:
            return False
        if self._daily_risk_blocked():
            return False

        max_per_dir = int(self.params.get("max_trades_per_direction_per_day", 0))
        if max_per_dir > 0:
            if direction == Direction.LONG and self.trades_today_long >= max_per_dir:
                return False
            if direction == Direction.SHORT and self.trades_today_short >= max_per_dir:
                return False

        dmode = self.params["direction_mode"]
        if dmode == "long" and direction != Direction.LONG:
            return False
        if dmode == "short" and direction != Direction.SHORT:
            return False

        if not self._trend_filter_ok(ctx, direction):
            return False
        if not self._ema_filter_ok(ctx, direction):
            return False
        if not self._vwap_filter_ok(ctx, direction):
            return False
        if not self._atr_filter_ok():
            return False
        if not self._volatility_filter_ok():
            return False
        if not self._volume_filter_ok():
            return False
        if not self._day_of_week_filter_ok(state):
            return False
        if not self._news_filter_ok():
            return False
        return True

    def _try_enter_trade(self, ctx: MarketContext, broker: BrokerSim, direction: Direction) -> None:
        if not self._is_entry_allowed(ctx, broker, direction):
            return

        entry_price = ctx.ask if direction == Direction.LONG else ctx.bid
        sl_price, sl_dist = self._calc_sl(direction, entry_price)
        if sl_dist is None:
            return
        tp_price = self._calc_tp(direction, entry_price, sl_dist)

        # sl_dist is a raw price distance; by this project's "1 index
        # point == 1.0 raw price unit" convention (broker_model.
        # points_to_price), it doubles directly as calc_lot_size's
        # sl_index_points argument with no further conversion.
        lots = calc_lot_size(
            sl_dist, self.symbol_spec, self.params["lot_mode"],
            self.params["fixed_lots"], self.params["fixed_dollar_risk"],
            self.params["risk_percent"], broker.balance(),
        )

        if direction == Direction.LONG:
            ok = broker.buy(lots, sl_price, tp_price, self.params["trade_comment"])
        else:
            ok = broker.sell(lots, sl_price, tp_price, self.params["trade_comment"])

        if ok:
            self.trades_today += 1
            if direction == Direction.LONG:
                self.trades_today_long += 1
            else:
                self.trades_today_short += 1
            self._position_entry_time = ctx.now
            self._position_entry_price = entry_price
            self._breakeven_done = False
            self._trailing_active = False

    # -------------------------------------------------------------
    # Open-position management -- ports ManageTrailingStop() (both EAs)
    # plus breakeven and a time-stop, neither of which the reference
    # EAs have. Runs every M1 tick a position is open.
    # -------------------------------------------------------------
    def _trailing_offset(self, price: float) -> Optional[float]:
        if self.params["trailing_mode"] == "atr":
            atr = self._atr_calc.value
            if atr is None or atr <= 0:
                return None
            return self.params["trailing_atr_mult"] * atr
        return points_to_price(self.params["trailing_distance_points"], self.symbol_spec)

    def _manage_open_position(self, ctx: MarketContext, broker: BrokerSim) -> None:
        pos = broker.open_position()
        if pos is None:
            return

        price = ctx.bid if pos.direction == Direction.LONG else ctx.ask
        sign = 1.0 if pos.direction == Direction.LONG else -1.0
        profit_pts = (price - pos.open_price) * sign

        time_stop = self.params["time_stop_minutes"]
        if time_stop > 0 and self._position_entry_time is not None:
            elapsed_min = (ctx.now - self._position_entry_time).total_seconds() / 60.0
            if elapsed_min >= time_stop:
                broker.close_all()
                return

        if self.params["breakeven_enabled"] and not self._breakeven_done:
            if profit_pts >= self.params["breakeven_trigger_points"]:
                buf = points_to_price(self.params["breakeven_buffer_points"], self.symbol_spec)
                broker.modify_stop_loss(pos.open_price + buf * sign)
                self._breakeven_done = True

        if self.params["trailing_enabled"]:
            offset = self._trailing_offset(price)
            if offset and offset > 0:
                if not self._trailing_active and profit_pts >= self.params["trailing_trigger_points"]:
                    self._trailing_active = True
                if self._trailing_active:
                    new_sl = price - offset * sign
                    if pos.direction == Direction.LONG and new_sl > pos.sl:
                        broker.modify_stop_loss(new_sl)
                    elif pos.direction == Direction.SHORT and new_sl < pos.sl:
                        broker.modify_stop_loss(new_sl)

    def _check_force_close(self, ctx: MarketContext, broker: BrokerSim) -> None:
        if not self.params["force_close_enabled"]:
            return
        state = self._session_snapshot(ctx)
        if state.minutes_of_day >= state.force_close_min and broker.has_open_position():
            broker.close_all()

    # -------------------------------------------------------------
    # StrategyBase interface
    # -------------------------------------------------------------
    def initialize(self, ctx: MarketContext, broker: BrokerSim) -> None:
        # Unlike nas100's trend engine, the OR has no meaningful
        # warm-start: neither reference EA computes it retroactively at
        # OnInit either, it is always built live from streaming bars.
        self._check_daily_reset(ctx)

    def on_clock_tick(self, ctx: MarketContext, broker: BrokerSim) -> None:
        self._check_daily_reset(ctx)
        self._accumulate_opening_range(ctx)

        btf = self._breakout_tf()
        if ctx.just_closed(btf):
            self._process_breakout_bar_close(ctx, broker)

        self._manage_open_position(ctx, broker)
        self._check_force_close(ctx, broker)

    def on_deal_closed(self, deal: Deal, ctx: MarketContext) -> None:
        self.daily_realized_pnl += deal.net_profit
        if deal.net_profit < 0:
            self.losses_today += 1
        elif self.params.get("consecutive_loss_reset", False):
            self.losses_today = 0

        mode = self.params["stop_after_mode"]
        if mode == "first_winner" and deal.net_profit > 0:
            self.daily_blocked = True
        elif mode == "first_loser" and deal.net_profit < 0:
            self.daily_blocked = True
        elif mode == "n_trades" and self.trades_today >= self.params["stop_after_n"]:
            self.daily_blocked = True

        self._position_entry_time = None
        self._position_entry_price = None
        self._breakeven_done = False
        self._trailing_active = False

    @classmethod
    def param_space(cls) -> dict[str, ParamSpec]:
        return {
            # -- session / opening range --
            "session_timezone": ParamSpec("InpSessionTimezone", "America/New_York", kind="categorical"),
            "or_start_time": ParamSpec("InpOrStartTime", "09:30", kind="categorical"),
            "or_duration_minutes": ParamSpec("InpOrDurationMinutes", 15, low=5, high=60, step=5, kind="int"),
            "last_entry_time": ParamSpec("InpLastEntryTime", "15:30", kind="categorical"),
            "force_close_enabled": ParamSpec("InpForceCloseEnabled", True, kind="bool"),
            "force_close_time": ParamSpec("InpForceCloseTime", "15:55", kind="categorical"),
            "breakout_timeframe": ParamSpec("InpBreakoutTimeframe", "M5",
                                             choices=["M1", "M5", "M15", "M30"], kind="categorical"),

            # -- breakout detection --
            "direction_mode": ParamSpec("InpDirectionMode", "both", choices=["both", "long", "short"], kind="categorical"),
            # NOTE: "retest" is a reserved, not-yet-implemented 4th mode -- see module docstring.
            "breakout_trigger_mode": ParamSpec("InpBreakoutTriggerMode", "close",
                                                choices=["close", "touch", "next_bar_confirm"], kind="categorical"),
            "breakout_beyond_points": ParamSpec("InpBreakoutBeyondPoints", 0.0, low=0.0, high=50.0, step=1.0, kind="float"),

            # -- entry filters (all independently toggleable, off by default) --
            "use_trend_filter": ParamSpec("InpUseTrendFilter", False, kind="bool"),
            "trend_lookback_bars": ParamSpec("InpTrendLookbackBars", 20, low=5, high=100, step=5, kind="int"),
            "trend_threshold_pct": ParamSpec("InpTrendThresholdPct", 0.10, low=0.02, high=1.0, step=0.01, kind="float"),

            "use_ema_filter": ParamSpec("InpUseEmaFilter", False, kind="bool"),
            "ema_period": ParamSpec("InpEmaPeriod", 20, low=5, high=200, step=5, kind="int"),

            "use_vwap_filter": ParamSpec("InpUseVwapFilter", False, kind="bool"),

            "use_atr_filter": ParamSpec("InpUseAtrFilter", False, kind="bool"),
            "atr_period": ParamSpec("InpAtrPeriod", 14, low=5, high=50, step=1, kind="int"),
            "atr_min_points": ParamSpec("InpAtrMinPoints", 0.0, low=0.0, high=200.0, step=5.0, kind="float"),

            "use_volatility_filter": ParamSpec("InpUseVolatilityFilter", False, kind="bool"),
            "volatility_lookback_days": ParamSpec("InpVolatilityLookbackDays", 20, low=5, high=60, step=5, kind="int"),
            "volatility_max_multiplier": ParamSpec("InpVolatilityMaxMultiplier", 1.8, low=1.0, high=5.0, step=0.1, kind="float"),

            "use_volume_filter": ParamSpec("InpUseVolumeFilter", False, kind="bool"),
            "volume_lookback_bars": ParamSpec("InpVolumeLookbackBars", 20, low=5, high=100, step=5, kind="int"),
            "volume_min_multiplier": ParamSpec("InpVolumeMinMultiplier", 1.0, low=0.5, high=5.0, step=0.1, kind="float"),

            "use_day_of_week_filter": ParamSpec("InpUseDayOfWeekFilter", False, kind="bool"),
            "allowed_weekdays": ParamSpec("InpAllowedWeekdays", "0,1,2,3,4", kind="categorical"),   # Mon=0..Sun=6

            # Reserved integration point; always passes today (see _news_filter_ok).
            "use_news_filter": ParamSpec("InpUseNewsFilter", False, kind="bool"),

            # -- stop loss (sl_mode="atr" reserved, not implemented -- see module docstring) --
            "sl_mode": ParamSpec("InpSlMode", "fixed_points",
                                  choices=["fixed_points", "range_edge", "breakout_candle"], kind="categorical"),
            "fixed_sl_points": ParamSpec("InpFixedSlPoints", 40, low=10, high=150, step=5, kind="int"),
            "sl_buffer_points": ParamSpec("InpSlBufferPoints", 0.0, low=0.0, high=30.0, step=1.0, kind="float"),

            # -- take profit (no partial-exit mode -- see module docstring) --
            "tp_mode": ParamSpec("InpTpMode", "risk_reward", choices=["fixed_points", "risk_reward"], kind="categorical"),
            "fixed_tp_points": ParamSpec("InpFixedTpPoints", 80, low=10, high=300, step=5, kind="int"),
            "tp_risk_reward": ParamSpec("InpTpRiskReward", 1.5, low=1.0, high=5.0, step=0.1, kind="float"),

            # -- position sizing (reuses broker_model.LotMode/calc_lot_size exactly; for
            # futures symbols volume_step=1.0, so "lots" here already means whole contracts) --
            "lot_mode": ParamSpec("InpLotMode", "FIXED_LOTS", choices=["FIXED_LOTS", "FIXED_DOLLARS", "PERCENT_EQUITY"],
                                  kind="categorical",
                                  enum_map={"FIXED_LOTS": 0, "FIXED_DOLLARS": 1, "PERCENT_EQUITY": 2}),
            "fixed_lots": ParamSpec("InpFixedLots", 1.0, low=1.0, high=50.0, step=1.0, kind="float"),
            "fixed_dollar_risk": ParamSpec("InpFixedDollarRisk", 500.0, low=50.0, high=5000.0, kind="float"),
            "risk_percent": ParamSpec("InpRiskPercent", 1.0, low=0.1, high=5.0, kind="float"),

            # -- daily risk controls --
            "max_trades_per_day": ParamSpec("InpMaxTradesPerDay", 1, low=1, high=10, step=1, kind="int"),
            # 0 = disabled (only the overall max_trades_per_day cap applies). When >0,
            # each direction (long/short) gets its OWN independent daily cap on top of
            # max_trades_per_day -- e.g. 2 here + max_trades_per_day=4 means "at most 2
            # longs AND at most 2 shorts, 4 total" rather than a shared pool of 4 that
            # one direction could exhaust alone.
            "max_trades_per_direction_per_day": ParamSpec("InpMaxTradesPerDirectionPerDay", 0,
                                                            low=0, high=10, step=1, kind="int"),
            "max_losses_per_day": ParamSpec("InpMaxLossesPerDay", 2, low=1, high=10, step=1, kind="int"),
            "consecutive_loss_reset": ParamSpec("InpConsecutiveLossReset", False, kind="bool"),
            "daily_profit_target": ParamSpec("InpDailyProfitTarget", 0.0, low=0.0, high=10000.0, kind="float"),   # 0 = disabled
            "daily_loss_limit": ParamSpec("InpDailyLossLimit", 0.0, low=0.0, high=10000.0, kind="float"),         # 0 = disabled
            "stop_after_mode": ParamSpec("InpStopAfterMode", "none",
                                          choices=["none", "first_winner", "first_loser", "n_trades"], kind="categorical"),
            "stop_after_n": ParamSpec("InpStopAfterN", 1, low=1, high=10, step=1, kind="int"),

            # -- trade management --
            "breakeven_enabled": ParamSpec("InpBreakevenEnabled", False, kind="bool"),
            "breakeven_trigger_points": ParamSpec("InpBreakevenTriggerPoints", 20, low=5, high=200, step=5, kind="int"),
            "breakeven_buffer_points": ParamSpec("InpBreakevenBufferPoints", 0.0, low=0.0, high=20.0, step=1.0, kind="float"),

            "trailing_enabled": ParamSpec("InpTrailingEnabled", False, kind="bool"),
            "trailing_mode": ParamSpec("InpTrailingMode", "fixed", choices=["fixed", "atr"], kind="categorical"),
            "trailing_trigger_points": ParamSpec("InpTrailingTriggerPoints", 30, low=5, high=200, step=5, kind="int"),
            "trailing_distance_points": ParamSpec("InpTrailingDistancePoints", 20, low=5, high=200, step=5, kind="int"),
            "trailing_atr_mult": ParamSpec("InpTrailingAtrMult", 2.0, low=0.5, high=5.0, step=0.25, kind="float"),

            "time_stop_minutes": ParamSpec("InpTimeStopMinutes", 0, low=0, high=480, step=15, kind="int"),   # 0 = disabled

            # -- admin --
            "trade_comment": ParamSpec("InpTradeComment", "ORB_SCALPER", kind="categorical"),
        }
