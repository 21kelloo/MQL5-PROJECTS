"""Python port of "Overnight Drift" (OvernightDrift_EA.mq5 / "Overnight
nas.mq5"), refined per explicit instruction to require a VWAP
confirmation before entering (the source EA entered unconditionally
within a fixed 30-minute window; that fixed-window entry is REPLACED
here by "wait for the first M15 candle, from the overnight session's
open onward, to close above the session-anchored VWAP" -- everything
else -- exit at London open, the optional red-day filter -- is
unchanged. SL/TP additionally supports a PERCENT mode (sl_tp_mode),
sizing the stop/target as a % of the entry price itself rather than a
fixed point count, since NQ's price level moved roughly 4x over the
2020-2026 backtest window.).

Faithful-port mapping:
    g_lastEntryDay -> self.session_anchor_date (also anchors the VWAP)
    g_prevDayRed / g_rthOpenCaptured / g_rthOpenPrice / g_lastRTHDay
        -> self.prev_day_red / self._rth_open_captured / self._rth_open_price / self._last_rth_eval_date
    InWindow() (wrap-past-midnight window check) -> _in_window()

Timezone handling: the source EA is explicitly "ALL TIMES ARE BROKER/
SERVER TIME" with hardcoded hour/minute inputs. Converted here to real
America/New_York wall-clock time via zoneinfo (matching this project's
established convention -- see core/session.py), using the EA's own
documented defaults BACKED OUT to ET (broker = ET+8h, confirmed by the
EA's own RTH default of 17:30-00:00 broker == 09:30-16:00 ET, the
standard NYSE/Nasdaq cash session): entry (session open) 17:05 ET,
exit (London open) 03:00 ET the FOLLOWING calendar day, RTH 09:30-16:00
ET for the red-day filter. This is the correct, DST-safe fix for the
same reason every other strategy in this project uses zoneinfo instead
of a fixed broker-time offset: a constant "+8h" relationship only holds
if the broker's own DST transition dates exactly match the US ones,
which is not guaranteed and not how any of this project's other ported
EAs are handled.

Single-timeframe-plus-M15 strategy: required_timeframes=[M15] purely
for the VWAP-confirmation close check; clock_tf (M1, by convention)
drives the session/window/exit logic exactly as in every other
strategy here.
"""
from __future__ import annotations

import math
from datetime import date
from typing import ClassVar, Optional
from zoneinfo import ZoneInfo

import pandas as pd

from quant_research.core.broker_model import LotMode, calc_lot_size, points_to_price
from quant_research.core.indicators import SessionVWAP
from quant_research.core.strategy_base import (
    BrokerSim, Deal, Direction, MarketContext, ParamSpec, StrategyBase,
)
from quant_research.core.timeframe import Timeframe


def _minutes_of_day(hhmm: str) -> int:
    hh, _, mm = hhmm.partition(":")
    return int(hh) * 60 + (int(mm) if mm else 0)


def _in_window(now_min: int, a: int, b: int) -> bool:
    """Ports InWindow(): True if now_min is inside [a, b) on the
    minutes-of-day clock, wrap-aware (a > b means the window crosses
    midnight, e.g. entry 17:05 -> exit 03:00)."""
    if a == b:
        return False
    if a < b:
        return a <= now_min < b
    return now_min >= a or now_min < b


class OvernightDriftStrategy(StrategyBase):
    required_timeframes: ClassVar[list[Timeframe]] = [Timeframe.M15]
    bar_close_priority: ClassVar[list[Timeframe]] = [Timeframe.M15]

    def __init__(self, params: dict, symbol_spec):
        defaults = {k: v.default for k, v in self.param_space().items()}
        merged = {**defaults, **(params or {})}
        if isinstance(merged.get("lot_mode"), str):
            merged["lot_mode"] = LotMode(merged["lot_mode"])
        super().__init__(merged, symbol_spec)

        self._tz = ZoneInfo(self.params["session_timezone"])

        # -- overnight-session state (mirrors g_lastEntryDay + anchors the VWAP) --
        self.session_anchor_date: Optional[date] = None
        self.entry_taken_this_session: bool = False
        self._session_open_utc: Optional[pd.Timestamp] = None
        self._window_first_tick_utc: Optional[pd.Timestamp] = None
        self._vwap = SessionVWAP()

        # -- red-day filter state (mirrors g_prevDayRed/g_rthOpenCaptured/g_rthOpenPrice/g_lastRTHDay) --
        self.prev_day_red: bool = False
        self._rth_open_price: float = 0.0
        self._rth_open_captured: bool = False
        self._last_rth_eval_date: Optional[date] = None

    # -------------------------------------------------------------
    # Timezone helpers
    # -------------------------------------------------------------
    def _to_local(self, now_utc) -> pd.Timestamp:
        ts = pd.Timestamp(now_utc)
        ts = ts.tz_localize("UTC") if ts.tzinfo is None else ts.tz_convert("UTC")
        return ts.tz_convert(self._tz)

    def _session_open_utc_for(self, local_date: date, entry_min: int) -> pd.Timestamp:
        local_open = pd.Timestamp(local_date, tz=self._tz) + pd.Timedelta(minutes=entry_min)
        return local_open.tz_convert("UTC").tz_localize(None)

    # -------------------------------------------------------------
    # Red-day tracking -- ports UpdateRedDayFlag() exactly, same-day RTH window
    # -------------------------------------------------------------
    def _update_red_day_flag(self, ctx: MarketContext, now_min: int, today: date,
                              rth_start_min: int, rth_end_min: int) -> None:
        in_rth = _in_window(now_min, rth_start_min, rth_end_min)

        if not self._rth_open_captured and in_rth:
            self._rth_open_price = ctx.bid
            self._rth_open_captured = True

        if self._rth_open_captured and not in_rth:
            if today != self._last_rth_eval_date and self._rth_open_price > 0.0:
                close_px = ctx.bid
                self.prev_day_red = close_px < self._rth_open_price
                self._last_rth_eval_date = today
            self._rth_open_captured = False
            self._rth_open_price = 0.0

    # -------------------------------------------------------------
    # StrategyBase interface
    # -------------------------------------------------------------
    def initialize(self, ctx: MarketContext, broker: BrokerSim) -> None:
        pass   # source has no special warm-start behavior beyond the per-bar loop itself

    def on_clock_tick(self, ctx: MarketContext, broker: BrokerSim) -> None:
        local = self._to_local(ctx.now)
        now_min = local.hour * 60 + local.minute
        today = local.date()

        entry_min = _minutes_of_day(self.params["entry_time"])
        exit_min = _minutes_of_day(self.params["exit_time"])
        rth_start_min = _minutes_of_day(self.params["rth_start"])
        rth_end_min = _minutes_of_day(self.params["rth_end"])

        if self.params["use_red_day_filter"]:
            self._update_red_day_flag(ctx, now_min, today, rth_start_min, rth_end_min)

        # -- new overnight session begins the moment local time crosses entry_time on a new day --
        if today != self.session_anchor_date and now_min >= entry_min:
            self.session_anchor_date = today
            self.entry_taken_this_session = False
            self._window_first_tick_utc = None
            self._session_open_utc = self._session_open_utc_for(today, entry_min)

        in_overnight_window = _in_window(now_min, entry_min, exit_min)

        # -- EXIT: holding a position and we've left the overnight window --
        if broker.has_open_position() and not in_overnight_window:
            broker.close_all()
            return
        if broker.has_open_position():
            return

        # -- ENTRY: only inside the overnight window, once per session --
        if not in_overnight_window or self.entry_taken_this_session:
            return
        if self.params["use_red_day_filter"] and not self.prev_day_red:
            return

        if self.params["use_vwap_filter"]:
            # Refined behavior: wait for the first M15 candle (from the overnight
            # session's open onward) to CLOSE above the session-anchored VWAP.
            if not ctx.just_closed(Timeframe.M15) or self._session_open_utc is None:
                return
            self._vwap.recompute(ctx, Timeframe.M15, self._session_open_utc)
            m15_close = ctx.close(Timeframe.M15, 1)
            if m15_close is None or self._vwap.cur_bar <= 0.0:
                return
            if m15_close <= self._vwap.cur_bar:
                return   # not confirmed above the overnight VWAP yet -- keep waiting
        else:
            # Original EA behavior: enter unconditionally, once, within the
            # first 30 minutes of the overnight window -- no VWAP condition.
            # Anchored to the first tick REAL DATA ACTUALLY DELIVERS inside the
            # window, not to entry_min itself: NQ futures halt for a daily
            # maintenance break that overlaps this strategy's default entry
            # time (~17:00-18:00 ET), so a live EA (and this backtest) simply
            # never receives a tick at exactly entry_min on many days -- its
            # own "first 30 minutes" necessarily starts from whenever ticks
            # resume, exactly like the real EA would experience live.
            if self._window_first_tick_utc is None:
                self._window_first_tick_utc = ctx.now
            elapsed_min = (ctx.now - self._window_first_tick_utc).total_seconds() / 60.0
            if elapsed_min > 30:
                return

        self._try_enter(ctx, broker)

    def _try_enter(self, ctx: MarketContext, broker: BrokerSim) -> None:
        entry_price = ctx.ask

        if self.params["sl_tp_mode"] == "PERCENT":
            # Distances are a % of the ENTRY PRICE itself (not a fixed point count),
            # since NQ's price level moved ~9,000 -> ~20,000+ over 2020-2026 -- a fixed
            # point-based stop would be a wildly different % of price depending on the year.
            sl_pct = self.params["stop_loss_pct"]
            tp_pct = self.params["take_profit_pct"]
            sl_pts = entry_price * sl_pct / 100.0 if sl_pct > 0 else 0.0
            tp_pts = entry_price * tp_pct / 100.0 if tp_pct > 0 else 0.0
        else:
            sl_pts = self.params["stop_loss_points"]
            tp_pts = self.params["take_profit_points"]

        sl_dist = points_to_price(sl_pts, self.symbol_spec) if sl_pts > 0 else None
        tp_dist = points_to_price(tp_pts, self.symbol_spec) if tp_pts > 0 else None

        sl_price = (entry_price - sl_dist) if sl_dist else -math.inf
        tp_price = (entry_price + tp_dist) if tp_dist else math.inf

        lots = calc_lot_size(
            sl_pts if sl_pts > 0 else self.params["fixed_sizing_reference_points"],
            self.symbol_spec, self.params["lot_mode"],
            self.params["fixed_lots"], self.params["fixed_dollar_risk"],
            self.params["risk_percent"], broker.balance(),
        )
        if broker.buy(lots, sl_price, tp_price, self.params["trade_comment"]):
            self.entry_taken_this_session = True

    def on_deal_closed(self, deal: Deal, ctx: MarketContext) -> None:
        pass

    @classmethod
    def param_space(cls) -> dict[str, ParamSpec]:
        return {
            "session_timezone": ParamSpec("InpSessionTimezone", "America/New_York", kind="categorical"),
            "entry_time": ParamSpec("InpEntryTime", "17:05", kind="categorical"),
            "exit_time": ParamSpec("InpExitTime", "03:00", kind="categorical"),

            # Default True per explicit instruction (the refinement this port was built for);
            # False reproduces the ORIGINAL EA's unconditional first-30-minutes entry exactly.
            "use_vwap_filter": ParamSpec("InpUseVwapFilter", True, kind="bool"),

            "use_red_day_filter": ParamSpec("InpUseRedDayFilter", False, kind="bool"),
            "rth_start": ParamSpec("InpRTHStart", "09:30", kind="categorical"),
            "rth_end": ParamSpec("InpRTHEnd", "16:00", kind="categorical"),

            # Default POINTS with both distances at 0 reproduces the ORIGINAL EA (no SL/TP,
            # exit only at window end); PERCENT switches stop_loss_pct/take_profit_pct on instead.
            "sl_tp_mode": ParamSpec("InpSLTPMode", "POINTS", choices=["POINTS", "PERCENT"], kind="categorical"),
            "stop_loss_points": ParamSpec("InpStopLossPoints", 0, low=0, high=400, step=10, kind="int"),
            "take_profit_points": ParamSpec("InpTakeProfitPoints", 0, low=0, high=400, step=10, kind="int"),
            # only used when sl_tp_mode == PERCENT -- % of the entry price itself, not a fixed point count
            "stop_loss_pct": ParamSpec("InpStopLossPercent", 1.0, low=0.1, high=10.0, step=0.1, kind="float"),
            "take_profit_pct": ParamSpec("InpTakeProfitPercent", 1.5, low=0.1, high=15.0, step=0.1, kind="float"),
            # used only for lot sizing when the resolved SL distance is 0 (FIXED_DOLLARS/PERCENT_EQUITY still need
            # a distance to convert risk-money into a lot size even with no real stop attached)
            "fixed_sizing_reference_points": ParamSpec("InpFixedSizingReferencePoints", 100, low=20, high=400, step=10, kind="int"),

            "lot_mode": ParamSpec("InpLotMode", "FIXED_LOTS", choices=["FIXED_LOTS", "FIXED_DOLLARS", "PERCENT_EQUITY"],
                                  kind="categorical", enum_map={"FIXED_LOTS": 0, "FIXED_DOLLARS": 1, "PERCENT_EQUITY": 2}),
            "fixed_lots": ParamSpec("InpLots", 1.0, low=0.1, high=50.0, step=0.1, kind="float"),
            "fixed_dollar_risk": ParamSpec("InpFixedDollarRisk", 500.0, low=50.0, high=5000.0, kind="float"),
            "risk_percent": ParamSpec("InpRiskPercent", 1.0, low=0.1, high=5.0, kind="float"),

            "trade_comment": ParamSpec("InpComment", "OvernightDrift", kind="categorical"),
        }
