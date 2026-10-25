"""The generic, strategy-agnostic M1-clocked event loop. Ties together
MultiTimeframeData, MarketContext, SimulatedBroker, the fill model, and
a StrategyBase instance. Nothing in this file knows anything about the
NAS100 VWAP Pullback strategy specifically -- that is the entire point.
"""
from __future__ import annotations

from dataclasses import dataclass, field
from typing import Callable, Optional

import pandas as pd

from quant_research.core.bar_data import MultiTimeframeData
from quant_research.core.broker_model import SymbolSpec
from quant_research.core.fills import (
    Bar, SameBarTieBreak, check_sl_tp_hit, entry_fill_price,
    exit_fill_price_for_force_close, resolve_ask_bid,
)
from quant_research.core.strategy_base import (
    Deal, Direction, MarketContext, Position, StrategyBase,
)
from quant_research.core.timeframe import Timeframe


@dataclass
class RunConfig:
    magic: int = 0
    starting_balance: float = 10_000.0
    tie_break: SameBarTieBreak = SameBarTieBreak.PESSIMISTIC
    default_spread_points: float = 0.0   # used only if the native 'spread' field is unavailable
    same_bar_conflict_count: int = 0     # populated by the engine after the run, for the audit trail


class SimulatedBroker:
    """Concrete BrokerSim: mirrors CTrade plus the PositionsTotal()/
    PositionGetTicket() loop the EA hand-rolls for its single-position,
    single-magic bookkeeping (PositionExistsForEA, CloseAllEAPositions).
    """

    def __init__(self, spec: SymbolSpec, config: RunConfig,
                 on_deal_closed: Optional[Callable[[Deal], None]] = None):
        self.spec = spec
        self.config = config
        self._on_deal_closed = on_deal_closed
        self._position: Optional[Position] = None
        self.deals: list[Deal] = []
        self.same_bar_conflicts = 0
        self._current_bar: Optional[Bar] = None
        self._current_time = None

    # ---- called by the engine every M1 step, before strategy hooks ----

    def set_current_bar(self, bar: Bar, now) -> None:
        self._current_bar = bar
        self._current_time = now

    def check_sl_tp(self) -> None:
        if self._position is None or self._current_bar is None:
            return
        result = check_sl_tp_hit(
            self._position.direction, self._current_bar,
            self._position.sl, self._position.tp, self.config.tie_break,
        )
        if result.tied:
            self.same_bar_conflicts += 1
        if result.hit:
            self._close(result.reason, result.price, self._current_time)

    # ---- BrokerSim interface (mirrors CTrade) ----

    def buy(self, volume: float, sl: float, tp: float, comment: str) -> bool:
        return self._open(Direction.LONG, volume, sl, tp, comment)

    def sell(self, volume: float, sl: float, tp: float, comment: str) -> bool:
        return self._open(Direction.SHORT, volume, sl, tp, comment)

    def close_all(self) -> None:
        if self._position is None or self._current_bar is None:
            return
        price = exit_fill_price_for_force_close(
            self._position.direction, self._current_bar.open,
            self._current_bar.spread_points or self.config.default_spread_points, self.spec,
        )
        self._close("FORCE_CLOSE", price, self._current_time)

    def has_open_position(self) -> bool:
        return self._position is not None

    def open_position(self) -> Optional[Position]:
        return self._position

    def modify_stop_loss(self, new_sl: float) -> None:
        if self._position is not None:
            self._position.sl = new_sl

    def balance(self) -> float:
        return self.config.starting_balance + sum(d.net_profit for d in self.deals)

    def floating_pl(self, mark_price: float) -> float:
        if self._position is None:
            return 0.0
        sign = 1.0 if self._position.direction == Direction.LONG else -1.0
        price_diff = (mark_price - self._position.open_price) * sign
        money_per_point = self.spec.tick_value / self.spec.effective_tick_size()
        return price_diff * money_per_point * self._position.volume

    # ---- internal ----

    def _open(self, direction: Direction, volume: float, sl: float, tp: float, comment: str) -> bool:
        if self._position is not None or self._current_bar is None:
            return False
        price = entry_fill_price(
            direction, self._current_bar.open,
            self._current_bar.spread_points or self.config.default_spread_points, self.spec,
        )
        self._position = Position(
            direction=direction, volume=volume, open_price=price, open_time=self._current_time,
            sl=sl, tp=tp, magic=self.config.magic, comment=comment,
        )
        return True

    def _close(self, reason: str, price: float, time) -> None:
        pos = self._position
        if pos is None:
            return
        sign = 1.0 if pos.direction == Direction.LONG else -1.0
        money_per_point = self.spec.tick_value / self.spec.effective_tick_size()
        profit = (price - pos.open_price) * sign * money_per_point * pos.volume
        commission = self.spec.commission_per_lot * pos.volume
        deal = Deal(
            direction=pos.direction, volume=pos.volume, open_price=pos.open_price, close_price=price,
            open_time=pos.open_time, close_time=time, profit=profit, swap=0.0,
            commission=-abs(commission), reason=reason,
        )
        self.deals.append(deal)
        self._position = None
        if self._on_deal_closed is not None:
            self._on_deal_closed(deal)


@dataclass
class EquityPoint:
    time: object
    balance: float
    equity: float


@dataclass
class BacktestResult:
    deals: list[Deal]
    equity_curve: list[EquityPoint]
    same_bar_conflicts: int


def run_backtest(strategy: StrategyBase, data: MultiTimeframeData, spec: SymbolSpec,
                  config: Optional[RunConfig] = None,
                  on_checkpoint: Optional[Callable[[int, BacktestResult], None]] = None,
                  checkpoint_interval: Optional[int] = None) -> BacktestResult:
    """`on_checkpoint`/`checkpoint_interval` are optional and additive --
    omitted (the default), behavior is byte-identical to before. When
    supplied, `on_checkpoint(step_index, partial_result)` fires every
    `checkpoint_interval` bars with the accumulated deals/equity curve
    SO FAR (a live snapshot, not a re-simulation), enabling Optuna
    pruning (optimization/pruning.py) without any change to the
    simulation loop itself: if the callback raises (e.g.
    `optuna.TrialPruned`), it propagates straight out of this function
    exactly like any other exception -- the loop needs no special
    handling to support early termination.
    """
    config = config or RunConfig()
    data.reset()   # safe to call this same `data` object across repeated runs -- see MultiTimeframeData.reset()
    ctx = MarketContext(data, spec)

    def _on_deal_closed(deal: Deal) -> None:
        strategy.on_deal_closed(deal, ctx)

    broker = SimulatedBroker(spec, config, on_deal_closed=_on_deal_closed)

    def _populate_ctx_for_step(i: int) -> Bar:
        sim_time, _, closed_flags = data.step(i)
        ctx.now = pd.Timestamp(sim_time)
        ctx._closed_this_step = closed_flags

        clock = data.clock
        spread_points = float(clock.spread[i]) if len(clock.spread) else 0.0
        clock_bar = Bar(
            time=sim_time, open=float(clock.open[i]), high=float(clock.high[i]),
            low=float(clock.low[i]), close=float(clock.close[i]), spread_points=spread_points,
        )
        ctx.ask, ctx.bid = resolve_ask_bid(clock_bar.open, spread_points or config.default_spread_points, spec)
        broker.set_current_bar(clock_bar, sim_time)
        return clock_bar

    # Warm-start (mirrors OnInit): the live EA's OnInit already sees
    # real market history (iTime(...,0) etc. return valid data before
    # the first tick even arrives), so bar 0 is used ONLY to populate
    # ctx/cursors for initialize() -- it does not get its own separate
    # SL/TP-check/on_clock_tick/equity-point cycle, avoiding double
    # processing of the very first bar.
    if data.step_count() == 0:
        return BacktestResult(deals=[], equity_curve=[], same_bar_conflicts=0)

    _populate_ctx_for_step(0)
    strategy.initialize(ctx, broker)

    equity_curve: list[EquityPoint] = []

    for i in range(1, data.step_count()):
        clock_bar = _populate_ctx_for_step(i)

        # SL/TP is a resting broker-side order in real life -- it is
        # checked every bar independent of the strategy's own tick
        # logic, so it runs before the strategy's on_clock_tick.
        broker.check_sl_tp()

        # Mirrors the EA's entire OnTick body (order matters; see
        # StrategyBase.on_clock_tick docstring).
        strategy.on_clock_tick(ctx, broker)

        balance = balance_from(config.starting_balance, broker.deals)
        equity_curve.append(EquityPoint(time=ctx.now, balance=balance, equity=balance + broker.floating_pl(clock_bar.close)))

        if on_checkpoint is not None and checkpoint_interval and i % checkpoint_interval == 0:
            on_checkpoint(i, BacktestResult(deals=list(broker.deals), equity_curve=list(equity_curve),
                                             same_bar_conflicts=broker.same_bar_conflicts))

    return BacktestResult(deals=broker.deals, equity_curve=equity_curve, same_bar_conflicts=broker.same_bar_conflicts)


def balance_from(starting_balance: float, deals: list[Deal]) -> float:
    return starting_balance + sum(d.net_profit for d in deals)
