"""Port of "Holygrail vwap/vwap_trend_strategy" -- an implementation of
the Zarattini & Aziz (2023) VWAP system family ("VWAP: The Holy Grail
for Day Trading Systems", SSRN-4631351) -- from its original framework
(`rq_backtest`, not available in this environment) into this project's
StrategyBase interface, so it can run against the same cached data and
validated engine as every other strategy here.

This is a DIFFERENT strategy family from strategies/nas100_vwap_pullback.py:
that one waits for a multi-condition trend confluence THEN a specific
pullback candle before taking one discrete trade. This one is ALWAYS-IN
trend-following: on every bar it asks "which side of VWAP is price on"
and enforces that as the desired position, flipping immediately
whenever price closes across VWAP (the paper's "TT" variant). Optional
overlays (source's `stop_type`/`trailing_type`) add a stop-loss ("TTS")
and/or a trailing stop ("TTT").

Single-timeframe strategy: required_timeframes=[] -- run it with
whatever timeframe clock the source's "5-min bars" implies (Timeframe.M5
recommended, matching the source docstring's "Adapted to MNQ ... on
5-min bars").

Deviations from the source, made deliberately and documented rather
than silently replicated or silently fixed:

1. TIMEZONE BUG IN THE SOURCE, NOT REPLICATED. The source hardcodes
   `NY = timezone(timedelta(hours=-5))` -- a FIXED UTC-5 offset with no
   DST handling at all, meaning it is wrong by an hour for roughly half
   the year (should be UTC-4 in summer). This is exactly the kind of
   brittle hardcoded timezone conversion this project's session module
   (core/session.py) was built to avoid. This port uses that proper
   zoneinfo-based module instead -- a deliberate improvement, not a
   faithfulness bug, and worth knowing about if comparing results
   against someone else running the original script as-is.

2. `use_close_only` IS A DEAD PARAMETER IN THE SOURCE. Its `on_bar`
   has `if self.use_close_only: ref = px / else: ref = px` -- BOTH
   branches are identical; the "any cross" intrabar variant described
   in the docstring was never actually implemented. Faithfully ported
   as a no-op parameter (kept in param_space for interface parity, but
   it provably cannot change behavior either way) rather than "fixed"
   with a guessed intrabar implementation the source never specified.

3. ATR FORMULA IS AN ASSUMPTION. The source calls `self.add_indicator
   ("atr", kind="atr", period=14)` from a framework whose exact
   smoothing method isn't available to inspect. This port uses
   Wilder's smoothing (RMA) at period 14, the overwhelmingly standard
   default for "ATR" across trading platforms -- documented here as an
   assumption, not a verified match, since only stop_type="atr" /
   trailing_type="atr" (non-default) depend on it.

4. POSITION SIZING FOR size_method="full_equity" IS APPROXIMATED. The
   source's `self.size_pct_equity(equity_pct, price=price)` is an
   opaque call into the missing framework with no visible formula, and
   "invest equity_pct% of equity" doesn't have a single unambiguous
   meaning for a leveraged futures contract (unlike a stock, where it's
   just equity*pct/price). This port approximates it as a NOTIONAL
   exposure calculation using the contract's tick value (equity*pct /
   (price * tick_value/tick_size)), consistent with how this project's
   own broker_model.py already converts between price distance and
   money. size_method="risk_pct" and "fixed" have no such ambiguity and
   are exact translations.

5. NO TAKE-PROFIT. The source strategy has no fixed profit target at
   all (exits only via flip / stop / trailing / session-end) --
   this project's BrokerSim.buy/sell always takes an explicit `tp`
   argument, so entries here pass float('inf')/float('-inf') as a
   "never reached" sentinel, which core/fills.py's check_sl_tp_hit
   handles correctly (bar.high >= inf is always False) with zero
   changes needed to the fill/engine code.

6. FLIPS ARE TWO EXPLICIT ORDERS, NOT ONE REVERSING ORDER. The source
   framework's `self.buy()`/`self.sell()` appear to net/reverse an
   existing opposite position automatically (typical of most bar
   backtesting frameworks). This engine's BrokerSim has no such
   auto-reversal, so a flip here is broker.close_all() immediately
   followed by broker.buy()/sell() -- economically identical (both
   still fill at the same bar's open), just expressed as two explicit
   calls instead of one implicit one.
"""
from __future__ import annotations

import math
from typing import ClassVar, Optional

import pandas as pd

from quant_research.core.indicators import WilderATR
from quant_research.core.session import SessionClock, SessionConfig
from quant_research.core.strategy_base import (
    BrokerSim, Deal, Direction, MarketContext, ParamSpec, StrategyBase,
)
from quant_research.core.timeframe import Timeframe

ATR_PERIOD = 14   # hardcoded in the source too (add_indicator(..., period=14)), not a sweepable input there either


def _minutes(hhmm: str) -> int:
    hh, mm = hhmm.split(":")
    return int(hh) * 60 + int(mm)


class VWAPHolyGrailStrategy(StrategyBase):
    required_timeframes: ClassVar[list[Timeframe]] = []
    bar_close_priority: ClassVar[list[Timeframe]] = []

    def __init__(self, params: dict, symbol_spec):
        defaults = {k: v.default for k, v in self.param_space().items()}
        merged = {**defaults, **(params or {})}
        super().__init__(merged, symbol_spec)

        self._session_config = SessionConfig(
            timezone=self.params["session_timezone"],
            market_open=self.params["session_start"],
            no_trade_before=self.params["session_start"],
            last_entry=self.params["session_end"],
            force_close=self.params["session_end"],
        )
        self._session_clock = SessionClock(self._session_config)

        self._session_date = None
        self._cum_pv = 0.0
        self._cum_vol = 0.0
        self._vwap: Optional[float] = None
        self._day_flips = 0

        self._atr_calc = WilderATR(ATR_PERIOD)

        self._trailing_active = False
        self._trailing_entry_price: Optional[float] = None

    # -------------------------------------------------------------
    # Session / VWAP bookkeeping
    # -------------------------------------------------------------
    def _reset_session_if_new_day(self, is_new_day: bool) -> None:
        if is_new_day:
            self._cum_pv = 0.0
            self._cum_vol = 0.0
            self._vwap = None
            self._day_flips = 0

    def _update_vwap(self, high: float, low: float, close: float, volume: float) -> None:
        tp = (high + low + close) / 3.0
        vol = volume if volume and volume > 0 else 1.0
        self._cum_pv += tp * vol
        self._cum_vol += vol
        self._vwap = self._cum_pv / self._cum_vol if self._cum_vol > 0 else None

    # -------------------------------------------------------------
    # Risk overlays
    # -------------------------------------------------------------
    def _stop_distance(self, price: float) -> Optional[float]:
        st = self.params["stop_type"]
        if st == "fixed_pct":
            return price * (self.params["stop_pct"] / 100.0)
        if st == "atr":
            atr = self._atr_calc.value
            if atr is None or atr <= 0:
                return None
            return self.params["stop_atr_mult"] * atr
        return None

    def _trailing_offset(self, price: float) -> Optional[float]:
        tt = self.params["trailing_type"]
        if tt == "none":
            return None
        if tt == "atr":
            atr = self._atr_calc.value
            if atr is None or atr <= 0:
                return None
            return self.params["trailing_atr_mult"] * atr
        return price * (self.params["trailing_pct"] / 100.0)

    def _size(self, price: float, broker: BrokerSim) -> float:
        method = self.params["size_method"]
        equity = broker.balance()
        money_per_point = self.symbol_spec.tick_value / self.symbol_spec.effective_tick_size()

        if method == "fixed":
            qty = float(self.params["fixed_contracts"])
        elif method == "risk_pct":
            sl_dist = self._stop_distance(price)
            if sl_dist and sl_dist > 0:
                risk_money = equity * (self.params["risk_per_trade_pct"] / 100.0)
                qty = risk_money / (sl_dist * money_per_point)
            else:
                # No stop distance available (stop_type="none") -- source
                # falls through to full-equity sizing in this exact case
                # (see _size()'s elif/else chain); replicated here.
                qty = (equity * self.params["equity_pct"]) / (price * money_per_point)
        else:  # full_equity
            qty = (equity * self.params["equity_pct"]) / (price * money_per_point)

        step = self.symbol_spec.volume_step if self.symbol_spec.volume_step > 0 else 1.0
        qty = round(qty / step) * step
        qty = max(self.symbol_spec.volume_min, min(self.symbol_spec.volume_max, qty))
        return qty

    # -------------------------------------------------------------
    # StrategyBase interface
    # -------------------------------------------------------------
    def initialize(self, ctx: MarketContext, broker: BrokerSim) -> None:
        pass   # source has no special warm-start behavior beyond the per-bar loop itself

    def on_clock_tick(self, ctx: MarketContext, broker: BrokerSim) -> None:
        tf = ctx.clock_tf

        state = self._session_clock.update(ctx.now)
        self._reset_session_if_new_day(state.is_new_session_day)

        if not state.is_after_open or state.minutes_of_day >= state.force_close_min:
            return   # outside RTH entirely (source's _is_rth gate)

        high, low, close, vol = ctx.high(tf, 1), ctx.low(tf, 1), ctx.close(tf, 1), ctx.volume(tf, 1)
        if high is None or low is None or close is None:
            return

        self._atr_calc.update(high, low, close)
        self._update_vwap(high, low, close, vol or 0.0)

        vwap = self._vwap
        if vwap is None:
            return

        minutes_since_open = state.minutes_of_day - state.market_open_min
        minutes_before_close = state.force_close_min - state.minutes_of_day

        # -- 1) forced flatten near the close --
        exit_buffer = self.params["exit_before_close_min"]
        if (exit_buffer > 0 and minutes_before_close <= exit_buffer) or minutes_before_close <= 0:
            if broker.has_open_position():
                broker.close_all()
                self._trailing_active = False
            return

        # -- 2) trailing-stop update (runs every bar a position is open) --
        pos = broker.open_position()
        if pos is not None and self.params["trailing_type"] != "none":
            self._update_trailing_stop(pos, close, broker)

        # -- 3) entry-delay gate --
        if self.params["entry_delay_min"] > 0 and minutes_since_open < self.params["entry_delay_min"]:
            return

        # -- 4) desired side from close vs VWAP (+ buffer); use_close_only is a
        # dead parameter in the source (see module docstring point 2) --
        buf = close * (self.params["vwap_buffer_bps"] / 10000.0)
        if close > vwap + buf:
            desired = 1
        elif close < vwap - buf:
            desired = -1 if self.params["allow_short"] else 0
        else:
            desired = 0

        current = 0
        if pos is not None:
            current = 1 if pos.direction == Direction.LONG else -1

        if desired != 0 and current != desired:
            max_flips = self.params["max_daily_flips"]
            if max_flips != 0 and self._day_flips >= max_flips:
                return
            if pos is not None:
                broker.close_all()
            self._enter(desired, close, broker)
            self._day_flips += 1

    def _enter(self, desired: int, ref_price: float, broker: BrokerSim) -> None:
        qty = self._size(ref_price, broker)
        sl_dist = self._stop_distance(ref_price)
        if desired > 0:
            sl = (ref_price - sl_dist) if sl_dist else -math.inf
            broker.buy(qty, sl, math.inf, "vwap_hg")
        else:
            sl = (ref_price + sl_dist) if sl_dist else math.inf
            broker.sell(qty, sl, -math.inf, "vwap_hg")
        self._trailing_active = False
        self._trailing_entry_price = ref_price

    def _update_trailing_stop(self, pos, price: float, broker: BrokerSim) -> None:
        offset = self._trailing_offset(price)
        if not offset or offset <= 0 or self._trailing_entry_price is None:
            return
        sign = 1.0 if pos.direction == Direction.LONG else -1.0
        profit_dist = (price - self._trailing_entry_price) * sign
        activate_at = self.params["trailing_activate_atr"] * (self._atr_calc.value or 0.0)

        if not self._trailing_active:
            if profit_dist >= activate_at:
                self._trailing_active = True
            else:
                return

        new_sl = (price - offset) if pos.direction == Direction.LONG else (price + offset)
        # A trailing stop only ever moves in the trade's favor.
        if pos.direction == Direction.LONG and new_sl > pos.sl:
            broker.modify_stop_loss(new_sl)
        elif pos.direction == Direction.SHORT and new_sl < pos.sl:
            broker.modify_stop_loss(new_sl)

    def on_deal_closed(self, deal: Deal, ctx: MarketContext) -> None:
        pass

    @classmethod
    def param_space(cls) -> dict[str, ParamSpec]:
        return {
            "session_start": ParamSpec("session_start", "09:30", kind="categorical"),
            "session_end": ParamSpec("session_end", "16:00", kind="categorical"),
            "session_timezone": ParamSpec("session_timezone", "America/New_York", kind="categorical"),
            "entry_delay_min": ParamSpec("entry_delay_min", 5, low=0, high=60, step=1, kind="int"),
            "exit_before_close_min": ParamSpec("exit_before_close_min", 10, low=0, high=30, step=1, kind="int"),

            "use_close_only": ParamSpec("use_close_only", True, kind="bool"),   # dead param in source; see docstring
            "allow_short": ParamSpec("allow_short", True, kind="bool"),
            "vwap_buffer_bps": ParamSpec("vwap_buffer_bps", 15.0, low=0.0, high=50.0, step=0.5, kind="float"),

            "stop_type": ParamSpec("stop_type", "none", choices=["none", "fixed_pct", "atr"], kind="categorical"),
            "stop_pct": ParamSpec("stop_pct", 0.5, low=0.05, high=5.0, step=0.05, kind="float"),
            "stop_atr_mult": ParamSpec("stop_atr_mult", 1.5, low=0.25, high=5.0, step=0.25, kind="float"),

            "trailing_type": ParamSpec("trailing_type", "none", choices=["none", "fixed_pct", "atr"], kind="categorical"),
            "trailing_pct": ParamSpec("trailing_pct", 0.3, low=0.05, high=5.0, step=0.05, kind="float"),
            "trailing_atr_mult": ParamSpec("trailing_atr_mult", 2.0, low=0.25, high=10.0, step=0.25, kind="float"),
            "trailing_activate_atr": ParamSpec("trailing_activate_atr", 1.0, low=0.0, high=5.0, step=0.25, kind="float"),

            "size_method": ParamSpec("size_method", "risk_pct", choices=["full_equity", "risk_pct", "fixed"], kind="categorical"),
            "equity_pct": ParamSpec("equity_pct", 1.0, low=0.1, high=2.0, step=0.1, kind="float"),
            "risk_per_trade_pct": ParamSpec("risk_per_trade_pct", 1.0, low=0.1, high=5.0, step=0.1, kind="float"),
            "fixed_contracts": ParamSpec("fixed_contracts", 1, low=1, high=50, step=1, kind="int"),

            "max_daily_flips": ParamSpec("max_daily_flips", 2, low=0, high=20, step=1, kind="int"),
        }
