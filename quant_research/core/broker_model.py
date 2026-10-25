"""Broker unit-conversion primitives, ported 1:1 from NAS100_VWAP_Pullback_EA.mq5.

Kept deliberately separate from fills.py: this module only knows about
converting index points <-> price and money <-> lots. It has no opinion
about *when* or *at what price* an order actually executes (that is
fills.py's job).
"""
from __future__ import annotations

import math
from dataclasses import dataclass
from enum import Enum


def mql_round(x: float) -> float:
    """Replicates MQL5's MathRound: round-half-away-from-zero.

    Python's builtin round() uses round-half-to-even (banker's rounding),
    which can disagree with MQL5's MathRound exactly on .5 ties (e.g.
    round(2.5) == 2 in Python vs MathRound(2.5) == 3 in MQL5). Both
    IndexPointsToPrice and CalcLotSize use MathRound in the EA, so this
    helper is used everywhere the EA used MathRound, to avoid a subtle,
    hard-to-notice parity divergence at exact half-tick boundaries.
    """
    return math.floor(x + 0.5) if x >= 0 else math.ceil(x - 0.5)


class LotMode(str, Enum):
    """Mirrors ENUM_LOT_MODE."""
    FIXED_LOTS = "FIXED_LOTS"
    FIXED_DOLLARS = "FIXED_DOLLARS"
    PERCENT_EQUITY = "PERCENT_EQUITY"


@dataclass(frozen=True)
class SymbolSpec:
    """Mirrors the SymbolInfoDouble(...) calls the EA makes, plus fields
    the live EA doesn't need but a research framework does (commission,
    swap, and a version/hash for cache-invalidation when the broker's
    contract spec changes over time).
    """
    symbol: str
    digits: int
    point: float
    tick_size: float
    tick_value: float
    volume_step: float
    volume_min: float
    volume_max: float
    commission_per_lot: float = 0.0     # round-turn, account currency per 1.0 lot
    swap_long_per_lot: float = 0.0      # per day, account currency per 1.0 lot
    swap_short_per_lot: float = 0.0
    spec_version: str = ""              # e.g. download timestamp/hash; see data/cache.py

    def effective_tick_size(self) -> float:
        # Mirrors: if(tickSize <= 0) tickSize = _Point;
        return self.tick_size if self.tick_size > 0 else self.point


def points_to_price(index_points: float, spec: SymbolSpec) -> float:
    """Ports IndexPointsToPrice() exactly.

    1 "index point" == 1.0 raw price unit (NOT SYMBOL_POINT) -- matches
    trader convention for index CFDs (Entry=20000, TP=40 points ->
    Target=20040). The distance is snapped to the broker's actual tick
    size so the resulting price is always a valid order price, without
    ever assuming a fixed digit multiplier.
    """
    tick_size = spec.effective_tick_size()
    raw_distance = index_points * 1.0
    ticks = mql_round(raw_distance / tick_size)
    return ticks * tick_size


def calc_lot_size(
    sl_index_points: float,
    spec: SymbolSpec,
    lot_mode: LotMode,
    fixed_lots: float,
    fixed_dollar_risk: float,
    risk_percent: float,
    account_equity: float,
) -> float:
    """Ports CalcLotSize() exactly (all three ENUM_LOT_MODE branches)."""
    lots = fixed_lots

    if lot_mode != LotMode.FIXED_LOTS:
        tick_value = spec.tick_value if spec.tick_value > 0 else 1.0
        tick_size = spec.effective_tick_size()

        money_per_index_point_per_lot = (tick_value / tick_size) * 1.0
        if lot_mode == LotMode.FIXED_DOLLARS:
            risk_money = fixed_dollar_risk
        else:  # PERCENT_EQUITY
            risk_money = account_equity * risk_percent / 100.0

        denom = sl_index_points * money_per_index_point_per_lot
        lots = (risk_money / denom) if denom > 0 else fixed_lots

    step = spec.volume_step if spec.volume_step > 0 else 0.01
    lots = mql_round(lots / step) * step
    lots = max(spec.volume_min, min(spec.volume_max, lots))
    return lots
