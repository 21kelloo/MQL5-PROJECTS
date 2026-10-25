"""Trade-by-trade parity comparator: matches MT5 Tester deals (ground
truth) against the Python engine's deals via nearest-open-time matching
(robust to a missing/extra trade mid-sequence, unlike strict positional
pairing), then checks each match against tolerance bands.
"""
from __future__ import annotations

from dataclasses import dataclass, field
from typing import Optional

import pandas as pd

from quant_research.core.strategy_base import Deal
from quant_research.parity.mt5_report_parser import MT5Trade

DEFAULT_TIME_TOLERANCE = pd.Timedelta(minutes=30)
DEFAULT_PRICE_TOLERANCE_POINTS = 5.0
DEFAULT_PROFIT_TOLERANCE_PCT = 20.0


@dataclass
class TradeDiff:
    mt5_trade: Optional[MT5Trade]
    py_deal: Optional[Deal]
    time_diff: Optional[pd.Timedelta] = None
    price_diff: Optional[float] = None
    profit_diff: Optional[float] = None
    direction_match: bool = False
    reason_match: bool = False
    within_tolerance: bool = False
    note: str = ""


@dataclass
class ParityReport:
    mt5_trade_count: int
    py_trade_count: int
    matched: int
    diffs: list[TradeDiff] = field(default_factory=list)

    @property
    def unmatched(self) -> list[TradeDiff]:
        return [d for d in self.diffs if d.mt5_trade is None or d.py_deal is None]

    @property
    def mismatched(self) -> list[TradeDiff]:
        return [d for d in self.diffs if d.mt5_trade is not None and d.py_deal is not None and not d.within_tolerance]

    def summary(self) -> str:
        lines = [
            f"MT5 trades: {self.mt5_trade_count}   Python trades: {self.py_trade_count}   "
            f"Matched within tolerance: {self.matched}",
            f"Unmatched (no counterpart within time tolerance): {len(self.unmatched)}",
            f"Matched but outside price/direction/reason tolerance: {len(self.mismatched)}",
        ]
        for d in self.unmatched:
            side = "MT5-only" if d.py_deal is None else "Python-only"
            t = d.mt5_trade if d.mt5_trade is not None else d.py_deal
            open_time = t.open_time if hasattr(t, "open_time") else "?"
            lines.append(f"  [{side}] open_time={open_time}")
        for d in self.mismatched:
            lines.append(
                f"  [MISMATCH] mt5_open={d.mt5_trade.open_time} py_open={d.py_deal.open_time} "
                f"time_diff={d.time_diff} price_diff={d.price_diff:.2f} "
                f"profit_diff={d.profit_diff:.2f} direction_match={d.direction_match} "
                f"reason_match={d.reason_match} :: {d.note}"
            )
        return "\n".join(lines)


def compare_trades(
    mt5_trades: list[MT5Trade],
    py_deals: list[Deal],
    time_tolerance: pd.Timedelta = DEFAULT_TIME_TOLERANCE,
    price_tolerance_points: float = DEFAULT_PRICE_TOLERANCE_POINTS,
    profit_tolerance_pct: float = DEFAULT_PROFIT_TOLERANCE_PCT,
) -> ParityReport:
    mt5_sorted = sorted(mt5_trades, key=lambda t: t.open_time)
    py_sorted = sorted(py_deals, key=lambda d: pd.Timestamp(d.open_time))

    used_py: set[int] = set()
    diffs: list[TradeDiff] = []
    matched = 0

    for mt in mt5_sorted:
        best_j, best_dt = None, None
        for j, pyd in enumerate(py_sorted):
            if j in used_py:
                continue
            dt = abs(pd.Timestamp(pyd.open_time) - mt.open_time)
            if dt <= time_tolerance and (best_dt is None or dt < best_dt):
                best_j, best_dt = j, dt

        if best_j is None:
            diffs.append(TradeDiff(mt5_trade=mt, py_deal=None, note="no Python trade within time tolerance"))
            continue

        used_py.add(best_j)
        pyd = py_sorted[best_j]

        direction_match = mt.direction == pyd.direction.value
        price_diff = mt.open_price - pyd.open_price
        profit_diff = mt.net_profit - pyd.net_profit
        reason_match = (mt.reason == pyd.reason) or mt.reason == "OTHER" or pyd.reason == "OTHER"

        denom = max(abs(mt.net_profit), 1.0)
        profit_within = abs(profit_diff) / denom * 100.0 <= profit_tolerance_pct
        price_within = abs(price_diff) <= price_tolerance_points
        within = direction_match and price_within and reason_match and profit_within

        note = "" if within else "; ".join(filter(None, [
            "" if direction_match else "direction differs",
            "" if price_within else "entry price outside tolerance",
            "" if reason_match else "exit reason differs",
            "" if profit_within else "profit outside tolerance",
        ]))

        diffs.append(TradeDiff(
            mt5_trade=mt, py_deal=pyd, time_diff=best_dt, price_diff=price_diff,
            profit_diff=profit_diff, direction_match=direction_match, reason_match=reason_match,
            within_tolerance=within, note=note,
        ))
        if within:
            matched += 1

    for j, pyd in enumerate(py_sorted):
        if j not in used_py:
            diffs.append(TradeDiff(mt5_trade=None, py_deal=pyd, note="no MT5 trade within time tolerance"))

    return ParityReport(mt5_trade_count=len(mt5_sorted), py_trade_count=len(py_sorted),
                         matched=matched, diffs=diffs)
