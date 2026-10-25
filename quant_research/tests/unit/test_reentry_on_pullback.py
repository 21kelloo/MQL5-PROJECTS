"""reenter_on_new_pullback (default True, changes the DEFAULT strategy
behavior -- not a strictly backward-compatible opt-in like the other
Python-only params): confirms the trend engine's state machine re-arms
for a fresh qualifying pullback within the SAME continuing bias when
True, and confirms False reproduces the original EA-exact behavior
(state stuck at TRADE_TAKEN_WAIT_RESET until bias literally flips).
"""
from quant_research.config.symbols import futures_spec
from quant_research.core.strategy_base import Direction
from quant_research.strategies.nas100_vwap_pullback import (
    _CYCLE_TRADE_TAKEN_WAIT_RESET, _CYCLE_WAITING_PULLBACK, NAS100VWAPPullbackStrategy,
)

SPEC = futures_spec("NQ.c.0")


def _strategy(reenter=None):
    params = {}
    if reenter is not None:
        params["reenter_on_new_pullback"] = reenter
    return NAS100VWAPPullbackStrategy(params, SPEC)


def test_default_is_true():
    strat = _strategy()
    assert strat.params["reenter_on_new_pullback"] is True


def test_reenter_true_rearms_waiting_pullback_after_a_trade():
    strat = _strategy(reenter=True)
    strat.state = _CYCLE_WAITING_PULLBACK
    strat.bias = Direction.LONG

    class _NoopBroker:
        def has_open_position(self): return False
        def buy(self, *a, **k): return False
        def sell(self, *a, **k): return False
        def balance(self): return 100_000.0

    # Force a qualifying pullback so _try_enter_trade is reached.
    strat._is_qualifying_m5_pullback = lambda ctx, bias: True
    strat._try_enter_trade = lambda ctx, broker, direction: None
    strat._process_completed_m5_bar(ctx=None, broker=_NoopBroker())
    assert strat.state == _CYCLE_WAITING_PULLBACK   # re-armed, NOT stuck


def test_reenter_false_reproduces_legacy_ea_state_machine():
    strat = _strategy(reenter=False)
    strat.state = _CYCLE_WAITING_PULLBACK
    strat.bias = Direction.LONG
    strat._is_qualifying_m5_pullback = lambda ctx, bias: True
    strat._try_enter_trade = lambda ctx, broker, direction: None
    strat._process_completed_m5_bar(ctx=None, broker=None)
    assert strat.state == _CYCLE_TRADE_TAKEN_WAIT_RESET   # legacy: stuck until bias flips
