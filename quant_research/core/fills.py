"""Fill model: given a bar and an order/position, what price do we
actually get? Kept separate from broker_model.py (which only knows
unit conversion) since this is a genuinely new concern the live EA
never has to model -- MT5 fills real orders against a real order book;
here we have to approximate Ask/Bid and intra-bar path from OHLCV.

Documented assumption: SL/TP hit detection uses the native (bid-side)
High/Low directly, with no per-bar spread adjustment; spread is applied
only at the moments the EA explicitly reads SYMBOL_ASK/SYMBOL_BID for a
market order (entry, force-close). This keeps the model tractable while
staying faithful to the EA's actual order mechanics -- SL/TP levels are
themselves broker stop/limit orders resting on the bid-side book for a
BUY, ask-side for a SELL, and MT5's own native bars are bid-side, so no
additional spread correction is needed there.
"""
from __future__ import annotations

from dataclasses import dataclass
from enum import Enum
from typing import Optional

from quant_research.core.broker_model import SymbolSpec
from quant_research.core.strategy_base import Direction


class SameBarTieBreak(str, Enum):
    PESSIMISTIC = "PESSIMISTIC"          # default: assume SL hit first
    OPTIMISTIC = "OPTIMISTIC"            # assume TP hit first
    DIRECTIONAL = "DIRECTIONAL"          # Open -> farther extreme -> nearer extreme -> Close path heuristic


@dataclass
class Bar:
    time: object
    open: float
    high: float
    low: float
    close: float
    spread_points: float = 0.0


def resolve_ask_bid(bar_open: float, spread_points: float, spec: SymbolSpec) -> tuple[float, float]:
    """MT5 native bars are bid-side; ask = bid + spread. Used at the
    exact moments the EA reads SYMBOL_ASK/SYMBOL_BID for a market order:
    entry (TryEnterTrade) and force-close (CloseAllEAPositions).
    """
    bid = bar_open
    ask = bar_open + spread_points * spec.point
    return ask, bid


def entry_fill_price(direction: Direction, bar_open: float, spread_points: float, spec: SymbolSpec) -> float:
    """Mirrors TryEnterTrade: Buy() fills at Ask, Sell() fills at Bid."""
    ask, bid = resolve_ask_bid(bar_open, spread_points, spec)
    return ask if direction == Direction.LONG else bid


def exit_fill_price_for_force_close(direction: Direction, bar_open: float, spread_points: float, spec: SymbolSpec) -> float:
    """Mirrors CloseAllEAPositions: closing a BUY sells at Bid; closing
    a SELL buys at Ask."""
    ask, bid = resolve_ask_bid(bar_open, spread_points, spec)
    return bid if direction == Direction.LONG else ask


@dataclass
class ExitCheck:
    hit: bool
    reason: Optional[str] = None   # "SL" | "TP"
    price: Optional[float] = None
    gapped: bool = False
    tied: bool = False   # both SL and TP fell within this bar's range -- tie-break rule was invoked


def _worse_for_closing(direction: Direction, a: float, b: float) -> float:
    """Closing a BUY is a sell (lower price is worse); closing a SELL
    is a buy (higher price is worse)."""
    return min(a, b) if direction == Direction.LONG else max(a, b)


def check_sl_tp_hit(
    direction: Direction,
    bar: Bar,
    sl: float,
    tp: float,
    tie_break: SameBarTieBreak = SameBarTieBreak.PESSIMISTIC,
) -> ExitCheck:
    """Ports the SL/TP-hit-within-this-bar decision the live broker
    makes continuously and the EA never has to compute itself (SL/TP
    are native order-book orders in MT5). Checks native High/Low
    directly (see module docstring for the spread-handling assumption).
    """
    if direction == Direction.LONG:
        sl_hit = bar.low <= sl
        tp_hit = bar.high >= tp
    else:
        sl_hit = bar.high >= sl
        tp_hit = bar.low <= tp

    if not sl_hit and not tp_hit:
        return ExitCheck(hit=False)

    tied = sl_hit and tp_hit
    if tied:
        if tie_break == SameBarTieBreak.PESSIMISTIC:
            reason = "SL"
        elif tie_break == SameBarTieBreak.OPTIMISTIC:
            reason = "TP"
        else:  # DIRECTIONAL: Open -> farther extreme -> nearer extreme -> Close
            up_bar = bar.close >= bar.open
            path = [bar.open, bar.low, bar.high, bar.close] if up_bar else [bar.open, bar.high, bar.low, bar.close]
            reason = None
            for p in path[1:]:
                if direction == Direction.LONG:
                    if p <= sl:
                        reason = "SL"; break
                    if p >= tp:
                        reason = "TP"; break
                else:
                    if p >= sl:
                        reason = "SL"; break
                    if p <= tp:
                        reason = "TP"; break
            reason = reason or "SL"  # both technically hit; fall back to pessimistic if the path never resolves it
    elif sl_hit:
        reason = "SL"
    else:
        reason = "TP"

    level = sl if reason == "SL" else tp
    # Gap-through: if the bar's Open is already beyond the level, fill at
    # the worse-of {Open, level} for the trader, not the stale level.
    if direction == Direction.LONG:
        gapped = (reason == "SL" and bar.open <= level) or (reason == "TP" and bar.open >= level)
    else:
        gapped = (reason == "SL" and bar.open >= level) or (reason == "TP" and bar.open <= level)

    price = _worse_for_closing(direction, bar.open, level) if gapped else level
    return ExitCheck(hit=True, reason=reason, price=price, gapped=gapped, tied=tied)
