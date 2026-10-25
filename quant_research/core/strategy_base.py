"""The interface contract every strategy (this EA and future ones)
implements. Mirrors MQL5's own event model and shift-indexed price
access so ported strategy code reads almost identically to its .mq5
source -- the main defense against transcription errors when porting,
and what lets a structurally different future EA (single-timeframe, or
3+ timeframes) plug in by implementing only this interface.
"""
from __future__ import annotations

from abc import ABC, abstractmethod
from dataclasses import dataclass
from enum import Enum
from typing import Any, ClassVar, Optional, Protocol

from quant_research.core.bar_data import MultiTimeframeData
from quant_research.core.broker_model import SymbolSpec
from quant_research.core.timeframe import Timeframe


class Direction(str, Enum):
    LONG = "LONG"
    SHORT = "SHORT"


@dataclass
class ParamSpec:
    """One strategy parameter's optimizable range, described once and
    reused everywhere: Optuna search space, .set export, and
    sensitivity sweeps. `mql_name` is the exact, case-sensitive MQL5
    input variable name (e.g. "InpTrendThresholdPct"), so exported
    parameter sets can be pasted straight back into the EA.
    """
    mql_name: str
    default: Any
    low: Optional[float] = None
    high: Optional[float] = None
    step: Optional[float] = None
    choices: Optional[list] = None   # for categorical/enum params
    kind: str = "float"              # "float" | "int" | "categorical" | "bool"
    enum_map: Optional[dict] = None  # for categorical params backed by an MQL5 enum: {python_value: mql5_int}


@dataclass
class Position:
    direction: Direction
    volume: float
    open_price: float
    open_time: Any
    sl: float
    tp: float
    magic: int
    comment: str = ""


@dataclass
class Deal:
    """Mirrors the fields the EA reads off a closed deal in
    OnTradeTransaction (DEAL_PROFIT/SWAP/COMMISSION/REASON/TIME/PRICE).
    """
    direction: Direction
    volume: float
    open_price: float
    close_price: float
    open_time: Any
    close_time: Any
    profit: float
    swap: float
    commission: float
    reason: str   # "SL" | "TP" | "FORCE_CLOSE" | "MANUAL"

    @property
    def net_profit(self) -> float:
        # Mirrors: DEAL_PROFIT + DEAL_SWAP + DEAL_COMMISSION
        return self.profit + self.swap + self.commission


class MarketContext:
    """Shift-indexed market data access, mirroring
    iOpen/iHigh/iLow/iClose/iVolume(symbol, tf, shift): shift 0 is
    always the currently-forming bar (via the partial-bar aggregator),
    shift >= 1 is always a closed native bar.
    """

    def __init__(self, data: MultiTimeframeData, symbol_info: SymbolSpec):
        self._data = data
        self.symbol_info = symbol_info
        self.now = None
        self.ask: float = 0.0
        self.bid: float = 0.0
        self._closed_this_step: dict[Timeframe, bool] = {}

    def just_closed(self, tf: Timeframe) -> bool:
        """True exactly on the M1 step where timeframe tf's previous bar
        closed -- mirrors the EA's own `curM15BarTime != g_lastM15BarTime`
        / `curM5BarTime != g_lastM5BarTime` new-bar detection."""
        return self._closed_this_step.get(tf, False)

    @property
    def clock_tf(self) -> Timeframe:
        """The base clock timeframe driving this backtest -- for a
        strategy that operates on a single timeframe (no fixed,
        explicitly-known set of higher timeframes), this is how it
        finds out which one that is."""
        return self._data.clock_tf

    def open(self, tf: Timeframe, shift: int) -> Optional[float]:
        return self._data.open(tf, shift)

    def high(self, tf: Timeframe, shift: int) -> Optional[float]:
        return self._data.high(tf, shift)

    def low(self, tf: Timeframe, shift: int) -> Optional[float]:
        return self._data.low(tf, shift)

    def close(self, tf: Timeframe, shift: int) -> Optional[float]:
        return self._data.close(tf, shift)

    def volume(self, tf: Timeframe, shift: int) -> Optional[float]:
        return self._data.volume(tf, shift)

    def bar_time(self, tf: Timeframe, shift: int):
        return self._data.bar_time(tf, shift)

    def bars_since(self, tf: Timeframe, since_time) -> dict:
        return self._data.bars_since(tf, since_time)


class BrokerSim(Protocol):
    """Mirrors CTrade + the position-loop helpers the EA hand-rolls
    (PositionExistsForEA, CloseAllEAPositions, PositionsTotal loop).
    Concrete implementation lives in backtest_engine.SimulatedBroker.
    """

    def buy(self, volume: float, sl: float, tp: float, comment: str) -> bool: ...
    def sell(self, volume: float, sl: float, tp: float, comment: str) -> bool: ...
    def close_all(self) -> None: ...
    def has_open_position(self) -> bool: ...
    def open_position(self) -> Optional[Position]: ...
    def modify_stop_loss(self, new_sl: float) -> None:
        """Mirrors PositionModify: updates the resting SL level on the
        open position in place (no new deal, no round-trip cost) --
        the mechanism a trailing stop needs. No-op if no position is
        open. Additive: existing strategies that never call this are
        completely unaffected."""
        ...
    def balance(self) -> float:
        """Realized balance (starting balance + closed-deal net profit).
        Mirrors AccountInfoDouble(ACCOUNT_EQUITY) as read by CalcLotSize
        -- safe to use in place of true equity here because sizing only
        ever runs when no position is open (IsEntryAllowed's gate), so
        floating P/L is always zero at that instant."""
        ...


class StrategyBase(ABC):
    """One instance per backtest run; instance attributes ARE the
    strategy's state (the direct Python analogue of the EA's globals
    g_bias/g_state/g_dailyTradeCount/... becoming self.bias/self.state/
    self.daily_trade_count/...).
    """

    required_timeframes: ClassVar[list[Timeframe]] = []
    bar_close_priority: ClassVar[list[Timeframe]] = []

    def __init__(self, params: dict, symbol_spec: SymbolSpec):
        self.params = params
        self.symbol_spec = symbol_spec

    @abstractmethod
    def initialize(self, ctx: MarketContext, broker: BrokerSim) -> None:
        """Mirrors OnInit, including its immediate warm-start call --
        the EA never waits for a bar close before establishing state."""

    @abstractmethod
    def on_clock_tick(self, ctx: MarketContext, broker: BrokerSim) -> None:
        """Mirrors the EA's entire OnTick body, in the EA's own order:
        daily-reset check, then per-timeframe bar-close handling (via
        ctx.just_closed(tf)), then force-close. The EA's own ordering
        matters -- CheckDailyReset() must run before any bar-close
        handling, CheckForceClose() must run after -- so this single
        hook (rather than a separately-dispatched on_bar_close) is the
        mandatory one; it fires every base-clock (M1) bar."""

    def on_bar_close(self, tf: Timeframe, ctx: MarketContext, broker: BrokerSim) -> None:
        """Optional convenience hook: NOT called automatically by the
        engine (ordering guarantees between timeframes and session
        checks belong to the strategy, as in the real EA's OnTick).
        Available for a strategy's own on_clock_tick to delegate to,
        or for a future strategy with no such ordering sensitivity to
        use directly."""

    def on_deal_closed(self, deal: Deal, ctx: MarketContext) -> None:
        """Mirrors OnTradeTransaction. Default no-op; override if the
        strategy needs to react to closed deals (e.g. loss counting)."""

    def on_session_boundary(self, ctx: MarketContext, is_new_day: bool) -> None:
        """Mirrors PerformDailyReset. The engine supplies the boundary
        signal (date-key changed AND now >= session's market-open); the
        strategy owns what "resetting" actually means. Default no-op."""

    @classmethod
    @abstractmethod
    def param_space(cls) -> dict[str, ParamSpec]:
        """Single source of truth for Optuna search space, .set export,
        and sensitivity sweeps."""
