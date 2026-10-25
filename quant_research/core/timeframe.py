"""Timeframe enum shared by bar_data.py and strategy_base.py.

Kept in its own module (rather than inside strategy_base.py) so that
bar_data.py does not need to import strategy_base.py just to know what
a Timeframe is -- avoids a circular import between the two.
"""
from __future__ import annotations

from enum import Enum


class Timeframe(str, Enum):
    M1 = "M1"
    M5 = "M5"
    M15 = "M15"
    M30 = "M30"
    H1 = "H1"

    @property
    def minutes(self) -> int:
        return _MINUTES[self]


_MINUTES = {
    Timeframe.M1: 1,
    Timeframe.M5: 5,
    Timeframe.M15: 15,
    Timeframe.M30: 30,
    Timeframe.H1: 60,
}
