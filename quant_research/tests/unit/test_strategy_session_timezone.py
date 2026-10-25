"""Integration test for the strategy's OPT-IN zoneinfo session mode
(params["session_timezone"]) -- proves it is genuinely additive
(default behavior byte-for-byte unchanged, covered by the full existing
suite still passing) and that when engaged it resolves session
boundaries via real UTC<->America/New_York conversion through the
strategy's own _session_snapshot(), not just in core/session.py
isolation (already covered by test_session.py).
"""
import pandas as pd
import pytest

from quant_research.config.symbols import futures_spec
from quant_research.core.bar_data import MultiTimeframeData
from quant_research.strategies.nas100_vwap_pullback import NAS100VWAPPullbackStrategy


class _FakeCtx:
    def __init__(self, now: pd.Timestamp):
        self.now = now

    def bars_since(self, tf, since_time):
        import numpy as np
        empty = np.array([])
        return {"time": empty, "open": empty, "high": empty, "low": empty, "close": empty, "volume": empty}


def _strategy(session_timezone=None):
    params = {
        "market_open_time": "09:30", "no_trade_before_time": "09:30",
        "last_entry_time": "15:30", "force_close_time": "15:55",
        "use_auto_dst": False,
    }
    if session_timezone:
        params["session_timezone"] = session_timezone
    return NAS100VWAPPullbackStrategy(params, futures_spec("NQ.c.0"))


def test_legacy_mode_default_is_unchanged_when_session_timezone_absent():
    strat = _strategy(session_timezone=None)
    assert strat._session_timezone is None
    assert strat._session_clock is None
    now = pd.Timestamp("2021-07-06 09:30:00")  # broker-naive, no conversion in legacy mode
    now_min, schedule, today, session_open = strat._session_snapshot(_FakeCtx(now))
    assert now_min == 9 * 60 + 30
    assert schedule["market_open_min"] == 9 * 60 + 30
    assert session_open == pd.Timestamp("2021-07-06 09:30:00")


def test_timezone_mode_converts_utc_to_ny_local_winter():
    strat = _strategy(session_timezone="America/New_York")
    # 14:30 UTC on 2021-01-05 = 09:30 EST (winter, UTC-5).
    now = pd.Timestamp("2021-01-05 14:30:00", tz="UTC")
    now_min, schedule, today, session_open = strat._session_snapshot(_FakeCtx(now))
    assert now_min == 9 * 60 + 30
    # session_open must be expressed back in UTC-naive terms (matching
    # native bar timestamp convention), i.e. 14:30 UTC, NOT 09:30.
    assert session_open == pd.Timestamp("2021-01-05 14:30:00")
    assert today == pd.Timestamp("2021-01-05")


def test_timezone_mode_converts_utc_to_ny_local_summer():
    strat = _strategy(session_timezone="America/New_York")
    # 13:30 UTC on 2021-07-06 = 09:30 EDT (summer, UTC-4).
    now = pd.Timestamp("2021-07-06 13:30:00", tz="UTC")
    now_min, schedule, today, session_open = strat._session_snapshot(_FakeCtx(now))
    assert now_min == 9 * 60 + 30
    assert session_open == pd.Timestamp("2021-07-06 13:30:00")


def test_timezone_mode_force_close_threshold_shifts_with_dst():
    strat_winter = _strategy(session_timezone="America/New_York")
    strat_summer = _strategy(session_timezone="America/New_York")
    # 15:55 EST (winter) = 20:55 UTC.
    winter_now = pd.Timestamp("2021-01-05 20:55:00", tz="UTC")
    now_min_w, schedule_w, _, _ = strat_winter._session_snapshot(_FakeCtx(winter_now))
    assert now_min_w >= schedule_w["force_close_min"]
    # 15:55 EDT (summer) = 19:55 UTC -- a full hour earlier in UTC terms
    # than winter's force-close instant, proving the boundary is
    # genuinely DST-shifted, not a fixed UTC cutoff.
    summer_now = pd.Timestamp("2021-07-06 19:55:00", tz="UTC")
    now_min_s, schedule_s, _, _ = strat_summer._session_snapshot(_FakeCtx(summer_now))
    assert now_min_s >= schedule_s["force_close_min"]
    # Same UTC clock time (20:55) in summer should NOT be past force-close
    # yet relative to 19:55 -- confirm the two UTC instants differ.
    still_open_summer = pd.Timestamp("2021-07-06 19:00:00", tz="UTC")  # 15:00 EDT
    now_min_s2, schedule_s2, _, _ = strat_summer._session_snapshot(_FakeCtx(still_open_summer))
    assert now_min_s2 < schedule_s2["force_close_min"]


def test_timezone_mode_daily_reset_uses_local_calendar_date():
    strat = _strategy(session_timezone="America/New_York")
    ctx = _FakeCtx(pd.Timestamp("2021-07-06 13:30:00", tz="UTC"))  # 09:30 EDT
    strat._check_daily_reset(ctx)
    assert strat.session_date == pd.Timestamp("2021-07-06")

    # Later same UTC day but before next local session's open -> no reset.
    ctx2 = _FakeCtx(pd.Timestamp("2021-07-06 23:00:00", tz="UTC"))  # 19:00 EDT, still session_date
    strat._check_daily_reset(ctx2)
    assert strat.session_date == pd.Timestamp("2021-07-06")

    # Next local day at/after open -> resets.
    ctx3 = _FakeCtx(pd.Timestamp("2021-07-07 13:30:00", tz="UTC"))
    strat._check_daily_reset(ctx3)
    assert strat.session_date == pd.Timestamp("2021-07-07")
