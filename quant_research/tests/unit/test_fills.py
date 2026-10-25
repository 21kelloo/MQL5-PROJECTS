"""Layer 1 parity: fill model (entry/exit price, same-bar SL/TP
tie-break, gap-through handling). This module has no MQL5 equivalent
(the live EA never has to compute fills -- the broker does), so these
are specification tests against the approved plan's fill-model rules
rather than a port of existing code.
"""
from quant_research.core.broker_model import SymbolSpec
from quant_research.core.fills import (
    Bar, SameBarTieBreak, check_sl_tp_hit, entry_fill_price,
    exit_fill_price_for_force_close, resolve_ask_bid,
)
from quant_research.core.strategy_base import Direction

SPEC = SymbolSpec(symbol="NAS100", digits=2, point=0.01, tick_size=0.01, tick_value=1.0,
                   volume_step=0.01, volume_min=0.01, volume_max=100.0)


def test_resolve_ask_bid_bid_is_native_open_ask_adds_spread():
    # 20 spread points * 0.01 point size = 0.20 price units.
    ask, bid = resolve_ask_bid(20000.0, spread_points=20, spec=SPEC)
    assert bid == 20000.0
    assert ask == 20000.20


def test_entry_fill_price_buy_at_ask_sell_at_bid():
    assert entry_fill_price(Direction.LONG, 20000.0, 20, SPEC) == 20000.20
    assert entry_fill_price(Direction.SHORT, 20000.0, 20, SPEC) == 20000.0


def test_force_close_fill_price_closes_buy_at_bid_sell_at_ask():
    assert exit_fill_price_for_force_close(Direction.LONG, 20000.0, 20, SPEC) == 20000.0
    assert exit_fill_price_for_force_close(Direction.SHORT, 20000.0, 20, SPEC) == 20000.20


def test_sl_tp_no_hit():
    bar = Bar(time=None, open=20000, high=20010, low=19995, close=20005)
    result = check_sl_tp_hit(Direction.LONG, bar, sl=19900, tp=20100)
    assert result.hit is False


def test_sl_tp_single_hit_long():
    bar = Bar(time=None, open=20000, high=20010, low=19970, close=20005)
    result = check_sl_tp_hit(Direction.LONG, bar, sl=19980, tp=20100)
    assert result.hit is True and result.reason == "SL" and result.price == 19980
    assert result.tied is False


def test_sl_tp_single_hit_short():
    bar = Bar(time=None, open=20000, high=20030, low=19995, close=20010)
    result = check_sl_tp_hit(Direction.SHORT, bar, sl=20020, tp=19900)
    assert result.hit is True and result.reason == "SL" and result.price == 20020


def test_sl_tp_tie_pessimistic_default_picks_sl():
    bar = Bar(time=None, open=20000, high=20100, low=19900, close=20050)
    result = check_sl_tp_hit(Direction.LONG, bar, sl=19950, tp=20050, tie_break=SameBarTieBreak.PESSIMISTIC)
    assert result.tied is True
    assert result.reason == "SL"
    assert result.price == 19950


def test_sl_tp_tie_optimistic_picks_tp():
    bar = Bar(time=None, open=20000, high=20100, low=19900, close=20050)
    result = check_sl_tp_hit(Direction.LONG, bar, sl=19950, tp=20050, tie_break=SameBarTieBreak.OPTIMISTIC)
    assert result.tied is True
    assert result.reason == "TP"
    assert result.price == 20050


def test_sl_tp_tie_directional_up_bar_dips_to_low_first():
    # up bar (close >= open) -> path Open->Low->High->Close; Low path leg hits SL first.
    bar = Bar(time=None, open=20000, high=20100, low=19900, close=20050)
    result = check_sl_tp_hit(Direction.LONG, bar, sl=19950, tp=20050, tie_break=SameBarTieBreak.DIRECTIONAL)
    assert result.reason == "SL"


def test_sl_tp_tie_directional_down_bar_rallies_to_high_first():
    # down bar (close < open) -> path Open->High->Low->Close; for a SHORT, High leg hits SL first.
    bar = Bar(time=None, open=20000, high=20080, low=19900, close=19950)
    result = check_sl_tp_hit(Direction.SHORT, bar, sl=20050, tp=19950, tie_break=SameBarTieBreak.DIRECTIONAL)
    assert result.reason == "SL"


def test_gap_through_fills_at_worse_of_open_and_level_for_long_sl():
    # Gapped below SL entirely (Open already beyond SL) -> fill at Open (worse than stale SL level).
    bar = Bar(time=None, open=19800, high=19820, low=19700, close=19750)
    result = check_sl_tp_hit(Direction.LONG, bar, sl=19950, tp=20100)
    assert result.hit is True and result.reason == "SL"
    assert result.gapped is True
    assert result.price == 19800  # min(open, sl) since closing a LONG is worse at the lower price


def test_gap_through_fills_at_worse_of_open_and_level_for_short_sl():
    bar = Bar(time=None, open=20200, high=20250, low=20180, close=20220)
    result = check_sl_tp_hit(Direction.SHORT, bar, sl=20050, tp=19900)
    assert result.hit is True and result.reason == "SL"
    assert result.gapped is True
    assert result.price == 20200  # max(open, sl) since closing a SHORT is worse at the higher price
