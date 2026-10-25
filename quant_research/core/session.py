"""IANA-timezone-based session/DST resolution using Python's stdlib
`zoneinfo` (PEP 615) -- a general, provider-agnostic alternative to the
NAS100 EA's own broker-clock DST approximation (see
strategies/nas100_vwap_pullback.py's `_is_us_dst`/`_nth_sunday_of_month`,
which is deliberately preserved as-is for MT5/live-EA parity).

This module never hardcodes a DST start/end rule: `zoneinfo.ZoneInfo`
reads the IANA tzdata database, which encodes every historical
transition for its zone (including rule changes over time, e.g. the US
rule that changed in 2007) -- so a session boundary expressed as
"09:30 America/New_York" resolves correctly for any historical date
without ever manually adding or subtracting an hour.

Session config is expressed in LOCAL market time (the way a trader
actually thinks about it: "market opens at 9:30 New York time"), and
`SessionClock` converts each incoming UTC timestamp into that local
time to evaluate it -- the conversion direction the EA's own
approximation never had to perform (broker-time data never left broker
time), which is exactly why the EA's approach doesn't generalize to
UTC-timestamped data sources (e.g. Databento).
"""
from __future__ import annotations

from dataclasses import dataclass
from datetime import date
from typing import Optional
from zoneinfo import ZoneInfo

import pandas as pd


@dataclass(frozen=True)
class SessionConfig:
    """All four thresholds are "HH:MM" in LOCAL wall-clock time for
    `timezone` (an IANA name, e.g. "America/New_York"). Mirrors the
    EA's four session fields (market open / no-trade-before / last
    entry / force close) but with a single timezone-aware schedule
    instead of separate manually-maintained summer/winter schedules.
    """
    timezone: str
    market_open: str
    no_trade_before: str
    last_entry: str
    force_close: str


def _minutes_of_day(hhmm: str) -> int:
    parts = hhmm.split(":")
    hh = int(parts[0]) if parts[0] else 0
    mm = int(parts[1]) if len(parts) > 1 and parts[1] else 0
    return hh * 60 + mm


def to_local(now_utc: pd.Timestamp, tz_name: str) -> pd.Timestamp:
    """Converts a timestamp to local wall-clock time in `tz_name` via
    zoneinfo. `now_utc` may be tz-naive (assumed UTC, matching how
    Databento series are stored after cache round-tripping) or
    tz-aware in any zone. No manual DST offset math anywhere -- the
    IANA tzdata database (via zoneinfo) is authoritative for every
    historical date.
    """
    ts = pd.Timestamp(now_utc)
    if ts.tzinfo is None:
        ts = ts.tz_localize("UTC")
    else:
        ts = ts.tz_convert("UTC")
    return ts.tz_convert(ZoneInfo(tz_name))


def session_open_utc(local_date: date, config: SessionConfig) -> pd.Timestamp:
    """The UTC-naive timestamp corresponding to `config.market_open`
    local wall-clock time on `local_date` -- the reverse of `to_local`.
    Needed to compare a session boundary against raw (UTC-naive) data
    timestamps such as NativeSeries.time: constructing a local
    zoneinfo-aware timestamp for a specific date and converting it to
    UTC automatically applies the correct historical DST offset for
    that date (e.g. 09:30 America/New_York -> 13:30 UTC in July,
    14:30 UTC in January), with no manual offset math.
    """
    local_open = pd.Timestamp(local_date, tz=ZoneInfo(config.timezone)) + pd.Timedelta(
        minutes=_minutes_of_day(config.market_open))
    return local_open.tz_convert("UTC").tz_localize(None)


@dataclass(frozen=True)
class SessionState:
    local_time: pd.Timestamp
    minutes_of_day: int
    market_open_min: int
    no_trade_before_min: int
    last_entry_min: int
    force_close_min: int
    is_new_session_day: bool

    @property
    def is_after_open(self) -> bool:
        return self.minutes_of_day >= self.market_open_min

    @property
    def is_entry_window(self) -> bool:
        return self.no_trade_before_min <= self.minutes_of_day < self.last_entry_min

    @property
    def is_force_close_time(self) -> bool:
        return self.minutes_of_day >= self.force_close_min


class SessionClock:
    """Stateful session-day tracker -- the zoneinfo-based analogue of
    the strategy's own `_check_daily_reset`/`_perform_daily_reset`
    (`today != self.session_date and now_min >= market_open_min`), but
    evaluated against proper local market time instead of naive broker
    time. One instance per backtest/live run, `update()` called once
    per clock tick.
    """

    def __init__(self, config: SessionConfig):
        self.config = config
        self.current_session_date: Optional[date] = None

    def update(self, now_utc: pd.Timestamp) -> SessionState:
        local = to_local(now_utc, self.config.timezone)
        minutes_of_day = local.hour * 60 + local.minute
        market_open_min = _minutes_of_day(self.config.market_open)
        today = local.date()
        is_new_session_day = today != self.current_session_date and minutes_of_day >= market_open_min
        if is_new_session_day:
            self.current_session_date = today
        return SessionState(
            local_time=local,
            minutes_of_day=minutes_of_day,
            market_open_min=market_open_min,
            no_trade_before_min=_minutes_of_day(self.config.no_trade_before),
            last_entry_min=_minutes_of_day(self.config.last_entry),
            force_close_min=_minutes_of_day(self.config.force_close),
            is_new_session_day=is_new_session_day,
        )
