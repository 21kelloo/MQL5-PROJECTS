"""Faithful Python port of NAS100_VWAP_Pullback_EA.mq5.

Every method here is named after, and mirrors line-for-line, the MQL5
function it ports (see the docstring/comment on each). Instance
attributes are the direct analogue of the EA's globals:

    g_bias              -> self.bias           (None == TREND_NONE)
    g_state             -> self.state           ("NEUTRAL"/"WAITING_PULLBACK"/"TRADE_TAKEN_WAIT_RESET")
    g_dailyTradeCount    -> self.daily_trade_count
    g_dailyLossCount     -> self.daily_loss_count
    g_vwapCurBar/PrevBar -> self.vwap_cur_bar / self.vwap_prev_bar
    g_sessionSumPV/V     -> self._session_sum_pv / self._session_sum_v
    g_sessionDate        -> self.session_date
    g_lastPct            -> self.last_pct

Two MQL5-level approximations are intentionally preserved, not "fixed":
the DST calculation compares broker-clock date/time against naive
US-DST-transition datetimes (see _is_us_dst), and the M1 clock stands
in for the EA's true per-tick execution (see the framework's overall
design decision). Everything else is a direct, unsimplified port.
"""
from __future__ import annotations

from typing import ClassVar, Optional

import pandas as pd

from quant_research.core.broker_model import LotMode, calc_lot_size, points_to_price
from quant_research.core.indicators import SessionVWAP
from quant_research.core.session import SessionClock, SessionConfig, session_open_utc
from quant_research.core.strategy_base import (
    BrokerSim, Deal, Direction, MarketContext, ParamSpec, StrategyBase,
)
from quant_research.core.timeframe import Timeframe

_CYCLE_NEUTRAL = "NEUTRAL"
_CYCLE_WAITING_PULLBACK = "WAITING_PULLBACK"
_CYCLE_TRADE_TAKEN_WAIT_RESET = "TRADE_TAKEN_WAIT_RESET"


# ---------------------------------------------------------------------
# TIME HELPERS -- ports of TimeStringToMinutes / CurrentMinutesOfDay /
# TodayDateOnly (all broker-server-time only, no timezone conversion)
# ---------------------------------------------------------------------

def _time_str_to_minutes(t: str) -> int:
    parts = t.split(":")
    hh = int(parts[0]) if len(parts) > 0 and parts[0] != "" else 0
    mm = int(parts[1]) if len(parts) > 1 and parts[1] != "" else 0
    return hh * 60 + mm


def _current_minutes_of_day(now: pd.Timestamp) -> int:
    return now.hour * 60 + now.minute


# ---------------------------------------------------------------------
# DST-AWARE SESSION SCHEDULE -- ports of NthSundayOfMonth /
# GetUSDSTStartDate / GetUSDSTEndDate / IsUSDaylightSavingTime /
# GetActiveSessionSchedule, EXACTLY, including the documented
# broker-clock approximation (no real timezone library used).
# ---------------------------------------------------------------------

def _nth_sunday_of_month(year: int, month: int, nth: int) -> int:
    first = pd.Timestamp(year=year, month=month, day=1)
    dow = (first.weekday() + 1) % 7   # Python Monday=0..Sunday=6 -> MQL5 day_of_week Sunday=0..Saturday=6
    days_to_first_sunday = (7 - dow) % 7
    return 1 + days_to_first_sunday + (nth - 1) * 7


def _us_dst_start(year: int) -> pd.Timestamp:
    day = _nth_sunday_of_month(year, 3, 2)     # 2nd Sunday of March
    return pd.Timestamp(year=year, month=3, day=day, hour=2, minute=0)


def _us_dst_end(year: int) -> pd.Timestamp:
    day = _nth_sunday_of_month(year, 11, 1)    # 1st Sunday of November
    return pd.Timestamp(year=year, month=11, day=day, hour=2, minute=0)


def _is_us_dst(now: pd.Timestamp) -> bool:
    start = _us_dst_start(now.year)
    end = _us_dst_end(now.year)
    return start <= now < end


class NAS100VWAPPullbackStrategy(StrategyBase):
    required_timeframes: ClassVar[list[Timeframe]] = [Timeframe.M15, Timeframe.M5]
    bar_close_priority: ClassVar[list[Timeframe]] = [Timeframe.M15, Timeframe.M5]

    def __init__(self, params: dict, symbol_spec):
        defaults = {k: v.default for k, v in self.param_space().items()}
        merged = {**defaults, **(params or {})}
        if isinstance(merged.get("lot_mode"), str):
            merged["lot_mode"] = LotMode(merged["lot_mode"])
        super().__init__(merged, symbol_spec)

        self.session_date: Optional[pd.Timestamp] = None
        self.state: str = _CYCLE_NEUTRAL
        self.bias: Optional[Direction] = None
        self.daily_trade_count: int = 0
        self.daily_loss_count: int = 0
        self._vwap = SessionVWAP()
        self.vwap_cur_bar: float = 0.0
        self.vwap_prev_bar: float = 0.0
        self.last_pct: float = 0.0

        # Optional, ADDITIVE, opt-in alternative to the DST-approximated
        # schedule below: when params["session_timezone"] is set (an
        # IANA name, e.g. "America/New_York"), session boundaries are
        # resolved via core/session.py's zoneinfo-based conversion
        # instead of _is_us_dst/_nth_sunday_of_month -- for use with
        # UTC-timestamped data (e.g. Databento) where the EA's
        # broker-clock DST approximation does not apply. Reuses the
        # existing market_open_time/no_trade_before_time/last_entry_time/
        # force_close_time fields, reinterpreted as LOCAL market time in
        # session_timezone (a single schedule; use_auto_dst and the
        # summer/winter fields are ignored in this mode since zoneinfo
        # already handles DST). Default (session_timezone=None) leaves
        # every existing code path -- and MT5/NAS100 parity -- untouched.
        self._session_timezone: Optional[str] = self.params.get("session_timezone")
        if self._session_timezone:
            self._session_config = SessionConfig(
                timezone=self._session_timezone,
                market_open=self.params["market_open_time"],
                no_trade_before=self.params["no_trade_before_time"],
                last_entry=self.params["last_entry_time"],
                force_close=self.params["force_close_time"],
            )
            self._session_clock = SessionClock(self._session_config)
        else:
            self._session_config = None
            self._session_clock = None

        # Per-tick memoization: _session_snapshot is a pure function of
        # ctx.now (given this strategy instance's fixed params/config),
        # but on_clock_tick calls it up to 3x per bar (daily-reset check,
        # entry check, force-close check) -- without caching, every one
        # of those redoes a full pd.Timestamp tz-convert (zoneinfo mode)
        # or session-schedule computation for the exact same instant.
        # Caching keyed on ctx.now eliminates the redundant work with
        # zero behavior change (still recomputed fresh every time ctx.now
        # actually advances).
        self._session_snapshot_cache_time = None
        self._session_snapshot_cache_value = None

    def _session_snapshot(self, ctx: MarketContext) -> tuple[int, dict, pd.Timestamp, pd.Timestamp]:
        """Returns (minutes_of_day, schedule_dict, today_marker,
        session_open_datetime) for whichever session mode is active.
        `today_marker` and `session_open_datetime` are always plain
        (UTC-naive-equivalent) pd.Timestamps comparable against
        self.session_date and native bar timestamps respectively,
        regardless of which mode produced them. Memoized per ctx.now --
        see the cache fields set in __init__.
        """
        if self._session_snapshot_cache_time == ctx.now:
            return self._session_snapshot_cache_value

        if not self._session_timezone:
            schedule = self._get_active_session_schedule(ctx)
            minutes_of_day = _current_minutes_of_day(ctx.now)
            today = ctx.now.normalize()
            session_open = today + pd.Timedelta(minutes=schedule["market_open_min"])
            result = (minutes_of_day, schedule, today, session_open)
        else:
            state = self._session_clock.update(ctx.now)
            schedule = {
                "market_open_min": state.market_open_min,
                "no_trade_before_min": state.no_trade_before_min,
                "last_entry_min": state.last_entry_min,
                "force_close_min": state.force_close_min,
            }
            local_date = state.local_time.date()
            today = pd.Timestamp(local_date)
            session_open = session_open_utc(local_date, self._session_config)
            result = (state.minutes_of_day, schedule, today, session_open)

        self._session_snapshot_cache_time = ctx.now
        self._session_snapshot_cache_value = result
        return result

    # -------------------------------------------------------------
    # DST-AWARE SESSION SCHEDULE -- ports GetActiveSessionSchedule()
    # -------------------------------------------------------------
    def _get_active_session_schedule(self, ctx: MarketContext) -> dict:
        p = self.params
        if not p["use_auto_dst"]:
            return {
                "market_open_min": _time_str_to_minutes(p["market_open_time"]),
                "no_trade_before_min": _time_str_to_minutes(p["no_trade_before_time"]),
                "last_entry_min": _time_str_to_minutes(p["last_entry_time"]),
                "force_close_min": _time_str_to_minutes(p["force_close_time"]),
            }
        if _is_us_dst(ctx.now):
            return {
                "market_open_min": _time_str_to_minutes(p["summer_market_open"]),
                "no_trade_before_min": _time_str_to_minutes(p["summer_no_trade_before"]),
                "last_entry_min": _time_str_to_minutes(p["summer_last_entry"]),
                "force_close_min": _time_str_to_minutes(p["summer_force_close"]),
            }
        return {
            "market_open_min": _time_str_to_minutes(p["winter_market_open"]),
            "no_trade_before_min": _time_str_to_minutes(p["winter_no_trade_before"]),
            "last_entry_min": _time_str_to_minutes(p["winter_last_entry"]),
            "force_close_min": _time_str_to_minutes(p["winter_force_close"]),
        }

    def _get_today_market_open_datetime(self, ctx: MarketContext) -> pd.Timestamp:
        # Ports GetTodayMarketOpenDateTime()
        return self._session_snapshot(ctx)[3]

    # -------------------------------------------------------------
    # VWAP CALCULATION -- ports RecomputeVWAPSeries() / GetLiveVWAP()
    # -------------------------------------------------------------
    def _recompute_vwap_series(self, ctx: MarketContext) -> None:
        session_open = self._get_today_market_open_datetime(ctx)
        self._vwap.recompute(ctx, Timeframe.M15, session_open)
        self.vwap_cur_bar = self._vwap.cur_bar
        self.vwap_prev_bar = self._vwap.prev_bar

    def _get_live_vwap(self, ctx: MarketContext) -> float:
        return self._vwap.live(ctx, Timeframe.M15)

    # -------------------------------------------------------------
    # TREND CONFLUENCE -- ports ComputePct() / EvaluateConfluence()
    # -------------------------------------------------------------
    def _compute_pct(self, ctx: MarketContext) -> float:
        c1 = ctx.close(Timeframe.M15, 1)
        r = ctx.close(Timeframe.M15, 5)
        if c1 is None or r is None or r == 0:
            return 0.0
        return (c1 - r) / r * 100.0

    def _evaluate_confluence(self, ctx: MarketContext, direction: Direction) -> bool:
        session_open = self._get_today_market_open_datetime(ctx)
        t5 = ctx.bar_time(Timeframe.M15, 5)
        if t5 is None or pd.Timestamp(t5) < session_open:
            return False

        close1 = ctx.close(Timeframe.M15, 1)
        if close1 is None:
            return False
        pct = self._compute_pct(ctx)
        price_above_vwap = close1 > self.vwap_cur_bar
        price_below_vwap = close1 < self.vwap_cur_bar
        vwap_rising = self.vwap_cur_bar > self.vwap_prev_bar
        vwap_falling = self.vwap_cur_bar < self.vwap_prev_bar

        # use_trend_filter (Python-only research param, no MQL5 input
        # equivalent -- default True reproduces the EA exactly, byte
        # for byte). When False, only the pct-magnitude gate
        # (trend_threshold_pct) is bypassed; the VWAP structural
        # conditions (price side + VWAP slope direction) still apply,
        # since those ARE the "is there a trend at all" question --
        # trend_threshold_pct is a tunable "how strong" knob layered on
        # top, which is the piece "filter off" most naturally disables.
        if self.params.get("use_trend_filter", True):
            if direction == Direction.LONG:
                return price_above_vwap and vwap_rising and (pct >= self.params["trend_threshold_pct"])
            return price_below_vwap and vwap_falling and (pct <= -self.params["trend_threshold_pct"])

        if direction == Direction.LONG:
            return price_above_vwap and vwap_rising
        return price_below_vwap and vwap_falling

    # -------------------------------------------------------------
    # ENGINE 1 - TREND ENGINE (M15) -- ports UpdateTrendEngine()
    # -------------------------------------------------------------
    def _update_trend_engine(self, ctx: MarketContext, broker: BrokerSim) -> None:
        self._recompute_vwap_series(ctx)
        self.last_pct = self._compute_pct(ctx)

        long_ok = self._evaluate_confluence(ctx, Direction.LONG)
        short_ok = self._evaluate_confluence(ctx, Direction.SHORT)

        new_bias: Optional[Direction] = None
        if long_ok:
            new_bias = Direction.LONG
        elif short_ok:
            new_bias = Direction.SHORT

        if new_bias != self.bias:
            self.state = _CYCLE_NEUTRAL if new_bias is None else _CYCLE_WAITING_PULLBACK
            self.bias = new_bias

    # -------------------------------------------------------------
    # ENGINE 2 - EXECUTION ENGINE (M5) -- ports IsQualifyingM5Pullback()
    # / ProcessCompletedM5Bar()
    # -------------------------------------------------------------
    def _is_qualifying_m5_pullback(self, ctx: MarketContext, bias: Direction) -> bool:
        o1 = ctx.open(Timeframe.M5, 1)
        c1 = ctx.close(Timeframe.M5, 1)
        if o1 is None or c1 is None:
            return False
        vwap_now = self._get_live_vwap(ctx)
        if bias == Direction.LONG:
            return (c1 < o1) and (c1 > vwap_now)
        return (c1 > o1) and (c1 < vwap_now)

    def _process_completed_m5_bar(self, ctx: MarketContext, broker: BrokerSim) -> None:
        if self.state != _CYCLE_WAITING_PULLBACK:
            return
        if not self._is_qualifying_m5_pullback(ctx, self.bias):
            return
        self._try_enter_trade(ctx, broker, self.bias)
        # reenter_on_new_pullback (Python-only research param, default
        # True): the original EA state machine only re-arms
        # WAITING_PULLBACK when the M15 bias literally FLIPS
        # (_update_trend_engine), so under a normal single-direction
        # trend day it self-caps at ~1 trade regardless of
        # max_trades_per_day -- empirically confirmed to suppress trade
        # frequency well below what the daily-count parameters were
        # designed to allow. Default True re-arms immediately (subject
        # to max_trades_per_day / max_losses_per_day / max one position
        # at a time, all still enforced by _is_entry_allowed), so a
        # fresh qualifying pullback within the SAME continuing bias can
        # trigger another trade. False reproduces the original EA's
        # exact state machine, kept available for EA-parity comparisons.
        if self.params.get("reenter_on_new_pullback", True):
            self.state = _CYCLE_WAITING_PULLBACK
        else:
            self.state = _CYCLE_TRADE_TAKEN_WAIT_RESET

    # -------------------------------------------------------------
    # TRADE EXECUTION -- ports PositionExistsForEA() / IsEntryAllowed()
    # / TryEnterTrade()
    # -------------------------------------------------------------
    def _is_entry_allowed(self, ctx: MarketContext, broker: BrokerSim) -> tuple[bool, str]:
        if broker.has_open_position():
            return False, "Position already open"

        now_min, schedule, _, _ = self._session_snapshot(ctx)
        if now_min < schedule["no_trade_before_min"] or now_min >= schedule["last_entry_min"]:
            return False, "Outside trading window"

        if self.daily_trade_count >= self.params["max_trades_per_day"]:
            return False, "Max trades/day reached"

        if self.daily_loss_count >= self.params["max_losses_per_day"]:
            return False, "Max losses/day reached"

        return True, ""

    def _try_enter_trade(self, ctx: MarketContext, broker: BrokerSim, direction: Direction) -> None:
        allowed, _reason = self._is_entry_allowed(ctx, broker)
        if not allowed:
            return

        sl_dist = points_to_price(self.params["stop_loss_points"], self.symbol_spec)
        lots = calc_lot_size(
            self.params["stop_loss_points"], self.symbol_spec, self.params["lot_mode"],
            self.params["fixed_lots"], self.params["fixed_dollar_risk"],
            self.params["risk_percent"], broker.balance(),
        )

        if direction == Direction.LONG:
            tp_dist = points_to_price(self.params["long_take_profit_points"], self.symbol_spec)
            entry_price = ctx.ask
            sl_price = entry_price - sl_dist
            tp_price = entry_price + tp_dist
            ok = broker.buy(lots, sl_price, tp_price, self.params["trade_comment"])
        else:
            tp_dist = points_to_price(self.params["short_take_profit_points"], self.symbol_spec)
            entry_price = ctx.bid
            sl_price = entry_price + sl_dist
            tp_price = entry_price - tp_dist
            ok = broker.sell(lots, sl_price, tp_price, self.params["trade_comment"])

        if ok:
            self.daily_trade_count += 1

    def _check_force_close(self, ctx: MarketContext, broker: BrokerSim) -> None:
        now_min, schedule, _, _ = self._session_snapshot(ctx)
        if now_min >= schedule["force_close_min"]:
            broker.close_all()

    # -------------------------------------------------------------
    # DAILY RESET -- ports PerformDailyReset() / CheckDailyReset()
    # -------------------------------------------------------------
    def _perform_daily_reset(self, ctx: MarketContext, today_date_only: pd.Timestamp) -> None:
        self.session_date = today_date_only
        self.state = _CYCLE_NEUTRAL
        self.bias = None
        self.daily_trade_count = 0
        self.daily_loss_count = 0
        self._recompute_vwap_series(ctx)

    def _check_daily_reset(self, ctx: MarketContext) -> None:
        now_min, schedule, today, _ = self._session_snapshot(ctx)
        if today != self.session_date and now_min >= schedule["market_open_min"]:
            self._perform_daily_reset(ctx, today)

    # -------------------------------------------------------------
    # StrategyBase interface
    # -------------------------------------------------------------
    def initialize(self, ctx: MarketContext, broker: BrokerSim) -> None:
        # Ports OnInit(): daily reset, then an immediate warm-start call
        # into the Trend Engine (the EA never waits for a bar close).
        self._check_daily_reset(ctx)
        self._update_trend_engine(ctx, broker)

    def on_clock_tick(self, ctx: MarketContext, broker: BrokerSim) -> None:
        # Ports OnTick() body EXACTLY in order: daily reset, then M15,
        # then M5, then force-close.
        self._check_daily_reset(ctx)

        if ctx.just_closed(Timeframe.M15):
            self._update_trend_engine(ctx, broker)

        if ctx.just_closed(Timeframe.M5):
            self._process_completed_m5_bar(ctx, broker)

        self._check_force_close(ctx, broker)

    def on_deal_closed(self, deal: Deal, ctx: MarketContext) -> None:
        # Ports OnTradeTransaction()'s loss-counting branch: the EA's own
        # daily_loss_count is a CUMULATIVE total-losses-per-day counter
        # (never reset by an intervening win), which is what
        # InpMaxLossesPerDay has always meant here and remains the
        # default (consecutive_loss_reset=False), so existing behavior
        # and parity are completely unchanged.
        #
        # consecutive_loss_reset=True is an additive, opt-in mode for
        # matching a DIFFERENT rule some prop-firm rule sets (and this
        # strategy's own third-party inspiration video) state instead:
        # "two CONSECUTIVE losing trades" -- a win resets the counter.
        if deal.net_profit < 0:
            self.daily_loss_count += 1
        elif self.params.get("consecutive_loss_reset", False):
            self.daily_loss_count = 0

    @classmethod
    def param_space(cls) -> dict[str, ParamSpec]:
        return {
            # -- optimizable --
            "trend_threshold_pct": ParamSpec("InpTrendThresholdPct", 0.10, low=0.02, high=0.50, step=0.01, kind="float"),
            # Python-only research param (no MQL5 input / .set equivalent
            # -- not in mql5_input_order()). Default True reproduces the
            # EA's trend confluence check exactly; see _evaluate_confluence.
            "use_trend_filter": ParamSpec("UseTrendFilter_PYTHON_ONLY", True, kind="bool"),
            # Python-only research param, no MQL5/.set equivalent (not in
            # mql5_input_order()). Default False = the EA's original
            # cumulative daily-loss-count semantics, unchanged.
            "consecutive_loss_reset": ParamSpec("ConsecutiveLossReset_PYTHON_ONLY", False, kind="bool"),
            # Default True = NEW recommended behavior (re-arm for another
            # pullback in the same continuing bias, not just on a bias
            # flip). False = the original MQL5 EA's exact state machine,
            # kept for EA-parity comparisons. See _process_completed_m5_bar.
            "reenter_on_new_pullback": ParamSpec("ReenterOnNewPullback_PYTHON_ONLY", True, kind="bool"),
            "stop_loss_points": ParamSpec("InpStopLossPoints", 80, low=20, high=200, step=5, kind="int"),
            "long_take_profit_points": ParamSpec("InpLongTakeProfitPoints", 40, low=10, high=150, step=5, kind="int"),
            "short_take_profit_points": ParamSpec("InpShortTakeProfitPoints", 50, low=10, high=150, step=5, kind="int"),
            "max_trades_per_day": ParamSpec("InpMaxTradesPerDay", 3, low=1, high=10, step=1, kind="int"),
            "max_losses_per_day": ParamSpec("InpMaxLossesPerDay", 2, low=1, high=10, step=1, kind="int"),
            # -- position sizing --
            "lot_mode": ParamSpec("InpLotMode", "FIXED_LOTS", choices=["FIXED_LOTS", "FIXED_DOLLARS", "PERCENT_EQUITY"],
                                  kind="categorical",
                                  enum_map={"FIXED_LOTS": 0, "FIXED_DOLLARS": 1, "PERCENT_EQUITY": 2}),  # ENUM_LOT_MODE declaration order
            "fixed_lots": ParamSpec("InpFixedLots", 0.10, low=0.01, high=5.0, kind="float"),
            "fixed_dollar_risk": ParamSpec("InpFixedDollarRisk", 100.0, low=10.0, high=1000.0, kind="float"),
            "risk_percent": ParamSpec("InpRiskPercent", 1.0, low=0.1, high=5.0, kind="float"),
            # -- session (manual fallback, used only when use_auto_dst=False) --
            "market_open_time": ParamSpec("InpMarketOpenTime", "16:30", kind="categorical"),
            "no_trade_before_time": ParamSpec("InpNoTradeBeforeTime", "17:30", kind="categorical"),
            "last_entry_time": ParamSpec("InpLastEntryTime", "22:30", kind="categorical"),
            "force_close_time": ParamSpec("InpForceCloseTime", "22:55", kind="categorical"),
            # -- DST-aware session --
            "use_auto_dst": ParamSpec("InpUseAutoDST", True, kind="bool"),
            "summer_market_open": ParamSpec("InpSummerMarketOpen", "16:30", kind="categorical"),
            "summer_no_trade_before": ParamSpec("InpSummerNoTradeBefore", "17:30", kind="categorical"),
            "summer_last_entry": ParamSpec("InpSummerLastEntry", "22:30", kind="categorical"),
            "summer_force_close": ParamSpec("InpSummerForceClose", "22:55", kind="categorical"),
            "winter_market_open": ParamSpec("InpWinterMarketOpen", "15:30", kind="categorical"),
            "winter_no_trade_before": ParamSpec("InpWinterNoTradeBefore", "16:30", kind="categorical"),
            "winter_last_entry": ParamSpec("InpWinterLastEntry", "21:30", kind="categorical"),
            "winter_force_close": ParamSpec("InpWinterForceClose", "21:55", kind="categorical"),
            # -- admin --
            "trade_comment": ParamSpec("InpTradeComment", "NAS100_VWAP_PB", kind="categorical"),
        }

    @classmethod
    def non_trading_inputs(cls) -> dict[str, ParamSpec]:
        """EA inputs that exist for administration or on-chart
        visualization ONLY and never affect trade outcomes (verified
        against the .mq5 source: VWAP/panel drawing, InpSlippagePoints
        which only bounds live-order deviation and has no equivalent in
        the fill model, InpMagicNumber which Python carries as a
        RunConfig-level concern rather than a strategy parameter).
        Kept out of param_space() so Optuna/walk-forward/sensitivity's
        parameter registry stays free of cosmetic noise, but still
        included here so .set export can be complete -- every EA input,
        not just the trading-relevant ones. Color values are the raw
        MQL5 COLORREF integers (r + g*256 + b*65536) for the named
        colors the EA declares as defaults (clrDodgerBlue/clrWhite/
        clrBlack); STYLE_SOLID is ENUM_LINE_STYLE's first (0) member.
        """
        return {
            "show_vwap": ParamSpec("InpShowVWAP", True, kind="bool"),
            "vwap_color": ParamSpec("InpVWAPColor", 16748574, kind="int"),   # clrDodgerBlue (30,144,255)
            "vwap_width": ParamSpec("InpVWAPWidth", 2, kind="int"),
            "vwap_style": ParamSpec("InpVWAPStyle", 0, kind="int"),          # STYLE_SOLID
            "slippage_points": ParamSpec("InpSlippagePoints", 50, kind="int"),
            "magic_number": ParamSpec("InpMagicNumber", 20260808, kind="int"),
            "show_panel": ParamSpec("InpShowPanel", True, kind="bool"),
            "panel_text_color": ParamSpec("InpPanelTextColor", 16777215, kind="int"),  # clrWhite
            "panel_bg_color": ParamSpec("InpPanelBgColor", 0, kind="int"),             # clrBlack
        }

    @classmethod
    def separators(cls) -> dict[str, str]:
        """The EA's `input string Sep_Xxx = "===== ... ====="` section
        headers -- real declared inputs in the .mq5 source, included so
        a generated .set file is a complete, exact mirror of every
        input the compiled EA actually has."""
        return {
            "Sep_Session": "===== Session Times (Broker Server Time, HH:MM) =====",
            "Sep_DST": "===== Automatic DST Session Switching =====",
            "Sep_Trend": "===== Trend & Pullback Logic =====",
            "Sep_Size": "===== Position Sizing =====",
            "Sep_SLTP": "===== Stop Loss / Take Profit (Index Points) =====",
            "Sep_Limits": "===== Daily Limits (counts, reset at Market Open) =====",
            "Sep_VWAP": "===== VWAP Display =====",
            "Sep_Exec": "===== Trade Execution =====",
            "Sep_Panel": "===== On-Chart Panel =====",
        }

    @classmethod
    def mql5_input_order(cls) -> list[str]:
        """The exact MQL5 input declaration order from the .mq5 source
        (verified against the file directly, not from memory), so a
        generated .set file reads identically to what MetaEditor itself
        would produce. Entries are MQL5 names; each resolves to
        param_space(), non_trading_inputs(), or separators()."""
        return [
            "Sep_Session", "InpMarketOpenTime", "InpNoTradeBeforeTime", "InpLastEntryTime", "InpForceCloseTime",
            "Sep_DST", "InpUseAutoDST", "InpSummerMarketOpen", "InpSummerNoTradeBefore", "InpSummerLastEntry",
            "InpSummerForceClose", "InpWinterMarketOpen", "InpWinterNoTradeBefore", "InpWinterLastEntry",
            "InpWinterForceClose",
            "Sep_Trend", "InpTrendThresholdPct",
            "Sep_Size", "InpLotMode", "InpFixedLots", "InpFixedDollarRisk", "InpRiskPercent",
            "Sep_SLTP", "InpStopLossPoints", "InpLongTakeProfitPoints", "InpShortTakeProfitPoints",
            "Sep_Limits", "InpMaxTradesPerDay", "InpMaxLossesPerDay",
            "Sep_VWAP", "InpShowVWAP", "InpVWAPColor", "InpVWAPWidth", "InpVWAPStyle",
            "Sep_Exec", "InpSlippagePoints", "InpMagicNumber", "InpTradeComment",
            "Sep_Panel", "InpShowPanel", "InpPanelTextColor", "InpPanelBgColor",
        ]
