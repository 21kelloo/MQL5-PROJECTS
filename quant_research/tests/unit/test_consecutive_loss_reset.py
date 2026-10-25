"""consecutive_loss_reset (additive, opt-in): default False must
reproduce the EA's original cumulative daily-loss-count behavior
exactly (a win never resets the counter); True switches to counting
only CONSECUTIVE losses (a win resets the counter to 0), matching the
"two consecutive losing trades" rule described in the strategy's
third-party inspiration source rather than "two total losses."
"""
from quant_research.config.symbols import futures_spec
from quant_research.core.strategy_base import Deal, Direction
from quant_research.strategies.nas100_vwap_pullback import NAS100VWAPPullbackStrategy

SPEC = futures_spec("NQ.c.0")


def _deal(profit: float) -> Deal:
    return Deal(direction=Direction.LONG, volume=1.0, open_price=100.0, close_price=100.0,
                open_time=None, close_time=None, profit=profit, swap=0.0, commission=0.0, reason="TP")


def test_default_cumulative_behavior_unchanged():
    strat = NAS100VWAPPullbackStrategy({}, SPEC)
    assert strat.params["consecutive_loss_reset"] is False
    strat.on_deal_closed(_deal(-100.0), ctx=None)   # loss -> 1
    strat.on_deal_closed(_deal(50.0), ctx=None)      # win -> should NOT reset
    strat.on_deal_closed(_deal(-100.0), ctx=None)    # loss -> 2 (cumulative)
    assert strat.daily_loss_count == 2


def test_consecutive_mode_resets_on_win():
    strat = NAS100VWAPPullbackStrategy({"consecutive_loss_reset": True}, SPEC)
    strat.on_deal_closed(_deal(-100.0), ctx=None)   # loss -> 1
    strat.on_deal_closed(_deal(50.0), ctx=None)      # win -> resets to 0
    strat.on_deal_closed(_deal(-100.0), ctx=None)    # loss -> 1 (not 2)
    assert strat.daily_loss_count == 1


def test_consecutive_mode_still_counts_two_in_a_row():
    strat = NAS100VWAPPullbackStrategy({"consecutive_loss_reset": True}, SPEC)
    strat.on_deal_closed(_deal(-100.0), ctx=None)
    strat.on_deal_closed(_deal(-100.0), ctx=None)
    assert strat.daily_loss_count == 2


def test_consecutive_mode_win_after_two_losses_resets():
    strat = NAS100VWAPPullbackStrategy({"consecutive_loss_reset": True}, SPEC)
    strat.on_deal_closed(_deal(-100.0), ctx=None)
    strat.on_deal_closed(_deal(-100.0), ctx=None)
    strat.on_deal_closed(_deal(50.0), ctx=None)
    assert strat.daily_loss_count == 0
