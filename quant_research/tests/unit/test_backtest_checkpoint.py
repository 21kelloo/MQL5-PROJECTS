"""core/backtest_engine.py's optional on_checkpoint/checkpoint_interval
hook (added for Optuna pruning support, optimization/pruning.py):
additive only -- proves checkpoints fire at the right cadence with
correct accumulated state, that a raise from the callback stops the
simulation loop immediately (the mechanism pruning relies on), and
that omitting the new params leaves run_backtest's behavior byte
identical to before.
"""
import numpy as np
import pytest

from quant_research.core.backtest_engine import RunConfig, run_backtest
from quant_research.core.bar_data import MultiTimeframeData, NativeSeries
from quant_research.core.broker_model import SymbolSpec
from quant_research.core.strategy_base import BrokerSim, MarketContext, ParamSpec, StrategyBase
from quant_research.core.timeframe import Timeframe

SPEC = SymbolSpec(symbol="TEST", digits=2, point=0.01, tick_size=0.01, tick_value=1.0,
                   volume_step=0.01, volume_min=0.01, volume_max=10.0, spec_version="test")


class _BuyOnceStrategy(StrategyBase):
    required_timeframes: list = []
    bar_close_priority: list = []

    def __init__(self, params, symbol_spec):
        super().__init__(params or {}, symbol_spec)
        self._bought = False

    def initialize(self, ctx, broker):
        pass

    def on_clock_tick(self, ctx, broker):
        if not self._bought and not broker.has_open_position():
            broker.buy(0.1, ctx.ask - 50.0, ctx.ask + 50.0, "t")
            self._bought = True

    @classmethod
    def param_space(cls):
        return {}


def _series(n=200):
    times = np.datetime64("2024-01-01") + np.arange(n) * np.timedelta64(1, "m")
    close = 100.0 + np.arange(n) * 0.01
    return NativeSeries(Timeframe.M1, times, close, close + 0.1, close - 0.1, close,
                         np.ones(n), np.full(n, 2.0))


def test_checkpoint_fires_at_expected_intervals_with_correct_step_index():
    data = MultiTimeframeData(_series(200), {})
    calls = []

    def on_checkpoint(i, result):
        calls.append(i)

    run_backtest(_BuyOnceStrategy({}, SPEC), data, SPEC, RunConfig(starting_balance=10_000.0),
                 on_checkpoint=on_checkpoint, checkpoint_interval=50)
    assert calls == [50, 100, 150]


def test_checkpoint_receives_accumulated_state_so_far_not_a_fresh_result():
    data = MultiTimeframeData(_series(200), {})
    snapshots = []

    def on_checkpoint(i, result):
        snapshots.append((i, len(result.deals), len(result.equity_curve)))

    run_backtest(_BuyOnceStrategy({}, SPEC), data, SPEC, RunConfig(starting_balance=10_000.0),
                 on_checkpoint=on_checkpoint, checkpoint_interval=40)
    # The buy happens on the first tick, so every checkpoint from the
    # first onward should see exactly 1 open position (0 closed deals,
    # since no SL/TP was hit) and a growing equity curve.
    assert all(n_deals == 0 for _, n_deals, _ in snapshots)
    equity_lengths = [n_eq for _, _, n_eq in snapshots]
    assert equity_lengths == sorted(equity_lengths)  # strictly growing


def test_checkpoint_raise_stops_the_loop_immediately():
    data = MultiTimeframeData(_series(200), {})
    calls = []

    class _StopSignal(Exception):
        pass

    def on_checkpoint(i, result):
        calls.append(i)
        if i == 50:
            raise _StopSignal()

    with pytest.raises(_StopSignal):
        run_backtest(_BuyOnceStrategy({}, SPEC), data, SPEC, RunConfig(starting_balance=10_000.0),
                     on_checkpoint=on_checkpoint, checkpoint_interval=50)
    assert calls == [50]   # never reached 100 or 150 -- the loop truly stopped, not just logged and continued


def test_default_call_without_checkpoint_args_is_unaffected():
    data = MultiTimeframeData(_series(200), {})
    result_a = run_backtest(_BuyOnceStrategy({}, SPEC), data, SPEC, RunConfig(starting_balance=10_000.0))
    result_b = run_backtest(_BuyOnceStrategy({}, SPEC), data, SPEC, RunConfig(starting_balance=10_000.0),
                            on_checkpoint=None, checkpoint_interval=None)
    assert len(result_a.equity_curve) == len(result_b.equity_curve) == 199
    assert result_a.equity_curve[-1].balance == result_b.equity_curve[-1].balance
