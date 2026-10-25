"""Layer 1 parity: broker_model.py against hand-computed values from
IndexPointsToPrice()/CalcLotSize()/MathRound() in the .mq5 source.
"""
from quant_research.core.broker_model import (
    LotMode, SymbolSpec, calc_lot_size, mql_round, points_to_price,
)

NAS100 = SymbolSpec(
    symbol="NAS100", digits=2, point=0.01, tick_size=0.01, tick_value=1.0,
    volume_step=0.01, volume_min=0.01, volume_max=100.0,
)


def test_mql_round_half_away_from_zero_not_banker():
    # Python round() would give 2 (banker's rounding); MQL5 MathRound gives 3.
    assert mql_round(2.5) == 3
    assert mql_round(-2.5) == -3
    assert mql_round(0.5) == 1
    assert mql_round(1.4) == 1
    assert mql_round(1.6) == 2


def test_points_to_price_matches_spec_example():
    # Spec's canonical example: Entry=20000, TP=40 points -> Target=20040,
    # i.e. distance of exactly 40.00 in price, tick_size=0.01.
    dist = points_to_price(40, NAS100)
    assert dist == 40.00
    dist_sl = points_to_price(80, NAS100)
    assert dist_sl == 80.00


def test_points_to_price_snaps_to_tick_size():
    coarse = SymbolSpec(symbol="X", digits=1, point=0.5, tick_size=0.5, tick_value=1.0,
                         volume_step=0.01, volume_min=0.01, volume_max=100.0)
    # 41 points / 0.5 tick = 82 ticks exactly -> 41.0
    assert points_to_price(41, coarse) == 41.0
    # A tick_size that does not evenly divide -> nearest tick via mql_round
    odd = SymbolSpec(symbol="Y", digits=2, point=0.3, tick_size=0.3, tick_value=1.0,
                      volume_step=0.01, volume_min=0.01, volume_max=100.0)
    # 1 / 0.3 = 3.333.. -> round to 3 ticks -> 0.9
    assert round(points_to_price(1, odd), 10) == 0.9


def test_points_to_price_falls_back_to_point_when_tick_size_zero():
    spec = SymbolSpec(symbol="Z", digits=2, point=0.01, tick_size=0.0, tick_value=1.0,
                       volume_step=0.01, volume_min=0.01, volume_max=100.0)
    assert points_to_price(10, spec) == 10.00


def test_calc_lot_size_fixed_lots_mode_ignores_risk_inputs():
    lots = calc_lot_size(80, NAS100, LotMode.FIXED_LOTS, fixed_lots=0.30,
                          fixed_dollar_risk=999, risk_percent=99, account_equity=1234)
    assert lots == 0.30


def test_calc_lot_size_fixed_dollar_risk_mode():
    # money_per_index_point_per_lot = tick_value/tick_size = 1.0/0.01 = 100
    # denom = 80 * 100 = 8000; lots = 100 / 8000 = 0.0125 -> rounds to nearest 0.01 step -> 0.01
    lots = calc_lot_size(80, NAS100, LotMode.FIXED_DOLLARS, fixed_lots=0.10,
                          fixed_dollar_risk=100.0, risk_percent=1.0, account_equity=10000)
    assert lots == 0.01

    # Larger risk budget: risk=800 -> lots = 800/8000 = 0.10 exactly
    lots2 = calc_lot_size(80, NAS100, LotMode.FIXED_DOLLARS, fixed_lots=0.10,
                           fixed_dollar_risk=800.0, risk_percent=1.0, account_equity=10000)
    assert lots2 == 0.10


def test_calc_lot_size_percent_equity_mode():
    # equity=10000, risk_percent=1% -> risk_money=100; same denom as above (8000) -> 0.0125 -> 0.01
    lots = calc_lot_size(80, NAS100, LotMode.PERCENT_EQUITY, fixed_lots=0.10,
                          fixed_dollar_risk=0.0, risk_percent=1.0, account_equity=10000.0)
    assert lots == 0.01


def test_calc_lot_size_clamps_to_volume_min_and_max():
    tiny_risk = calc_lot_size(80, NAS100, LotMode.FIXED_DOLLARS, fixed_lots=0.10,
                               fixed_dollar_risk=0.01, risk_percent=1.0, account_equity=10000)
    assert tiny_risk == NAS100.volume_min

    huge_risk = calc_lot_size(1, NAS100, LotMode.FIXED_DOLLARS, fixed_lots=0.10,
                               fixed_dollar_risk=1_000_000, risk_percent=1.0, account_equity=10000)
    assert huge_risk == NAS100.volume_max
