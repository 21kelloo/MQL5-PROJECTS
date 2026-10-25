"""core/session.py: proves the zoneinfo-based session resolution is
genuinely timezone-correct across many years of REAL historical DST
transitions -- not a hardcoded rule table. Every assertion here uses a
UTC input and checks the resulting America/New_York local time/session
evaluation, since that UTC->local conversion is exactly the capability
the EA's own broker-clock DST approximation never needed (and doesn't
have).
"""
import pandas as pd
import pytest

from quant_research.core.session import SessionClock, SessionConfig, to_local

NY = "America/New_York"


@pytest.mark.parametrize("year", [2010, 2015, 2018, 2020, 2023, 2025])
def test_winter_offset_is_est_minus5_across_many_years(year):
    # Jan 15 UTC noon -> should always be 07:00 EST (UTC-5) in winter,
    # for every year -- zoneinfo derives this from tzdata, not a
    # hand-maintained rule.
    utc = pd.Timestamp(f"{year}-01-15 12:00:00", tz="UTC")
    local = to_local(utc, NY)
    assert local.hour == 7
    assert local.utcoffset().total_seconds() / 3600 == -5


@pytest.mark.parametrize("year", [2010, 2015, 2018, 2020, 2023, 2025])
def test_summer_offset_is_edt_minus4_across_many_years(year):
    # Jul 15 UTC noon -> 08:00 EDT (UTC-4) every year.
    utc = pd.Timestamp(f"{year}-07-15 12:00:00", tz="UTC")
    local = to_local(utc, NY)
    assert local.hour == 8
    assert local.utcoffset().total_seconds() / 3600 == -4


def test_spring_forward_transition_2020():
    # US DST started 2020-03-08 02:00 local (2nd Sunday of March).
    # 06:59 UTC = 01:59 EST (just before the jump).
    before = to_local(pd.Timestamp("2020-03-08 06:59:00", tz="UTC"), NY)
    assert (before.hour, before.minute) == (1, 59)
    assert before.utcoffset().total_seconds() / 3600 == -5
    # 07:00 UTC = 03:00 EDT (clocks jumped straight from 2am to 3am).
    after = to_local(pd.Timestamp("2020-03-08 07:00:00", tz="UTC"), NY)
    assert (after.hour, after.minute) == (3, 0)
    assert after.utcoffset().total_seconds() / 3600 == -4


def test_fall_back_transition_2020():
    # US DST ended 2020-11-01 02:00 local (1st Sunday of November).
    # 05:59 UTC = 01:59 EDT (just before the fallback).
    before = to_local(pd.Timestamp("2020-11-01 05:59:00", tz="UTC"), NY)
    assert before.utcoffset().total_seconds() / 3600 == -4
    # 06:00 UTC = 01:00 EST (clocks fell back from 2am to 1am).
    after = to_local(pd.Timestamp("2020-11-01 06:00:00", tz="UTC"), NY)
    assert (after.hour, after.minute) == (1, 0)
    assert after.utcoffset().total_seconds() / 3600 == -5


def test_pre_2007_rule_is_also_handled_correctly_by_tzdata():
    # The US DST rule changed in 2007 (previously 1st Sun April -> last
    # Sun October). A hardcoded "2nd Sunday March / 1st Sunday November"
    # rule (like the EA's own approximation, by design) would get this
    # WRONG -- 2006-04-02 was a Sunday and WAS the old DST start date,
    # but a 2nd-Sunday-of-March rule would never even look at April.
    # zoneinfo gets this right automatically because it reads the
    # actual historical IANA rule, not a fixed formula.
    before_old_start = to_local(pd.Timestamp("2006-04-02 06:59:00", tz="UTC"), NY)
    assert before_old_start.utcoffset().total_seconds() / 3600 == -5  # still EST
    after_old_start = to_local(pd.Timestamp("2006-04-02 07:01:00", tz="UTC"), NY)
    assert after_old_start.utcoffset().total_seconds() / 3600 == -4  # now EDT


def _session_config(**overrides):
    defaults = dict(timezone=NY, market_open="09:30", no_trade_before="10:30",
                     last_entry="15:30", force_close="15:55")
    defaults.update(overrides)
    return SessionConfig(**defaults)


def test_market_open_threshold_crosses_at_different_utc_hours_by_season():
    # "09:30 America/New_York" must resolve to DIFFERENT UTC clock
    # times in summer vs winter -- proof the threshold is genuinely
    # timezone-based, not a disguised fixed UTC offset.
    clock_winter = SessionClock(_session_config())
    winter_before = clock_winter.update(pd.Timestamp("2021-01-05 14:29:00", tz="UTC"))  # 09:29 EST
    winter_at = clock_winter.update(pd.Timestamp("2021-01-05 14:30:00", tz="UTC"))       # 09:30 EST
    assert winter_before.is_after_open is False
    assert winter_at.is_after_open is True

    clock_summer = SessionClock(_session_config())
    summer_before = clock_summer.update(pd.Timestamp("2021-07-06 13:29:00", tz="UTC"))   # 09:29 EDT
    summer_at = clock_summer.update(pd.Timestamp("2021-07-06 13:30:00", tz="UTC"))       # 09:30 EDT
    assert summer_before.is_after_open is False
    assert summer_at.is_after_open is True
    # Confirms the UTC crossing hour itself shifted by exactly the DST offset.
    assert winter_at.local_time.hour == summer_at.local_time.hour == 9


def test_entry_window_and_force_close_flags():
    clock = SessionClock(_session_config())
    pre_window = clock.update(pd.Timestamp("2021-07-06 14:00:00", tz="UTC"))   # 10:00 EDT, before no_trade_before
    assert pre_window.is_entry_window is False

    in_window = clock.update(pd.Timestamp("2021-07-06 15:00:00", tz="UTC"))    # 11:00 EDT
    assert in_window.is_entry_window is True
    assert in_window.is_force_close_time is False

    at_force_close = clock.update(pd.Timestamp("2021-07-06 19:55:00", tz="UTC"))  # 15:55 EDT
    assert at_force_close.is_force_close_time is True


def test_new_session_day_fires_once_per_local_calendar_day_at_open():
    clock = SessionClock(_session_config())
    # Before market open on day 1 -> not yet a new session.
    s0 = clock.update(pd.Timestamp("2021-07-06 12:00:00", tz="UTC"))  # 08:00 EDT
    assert s0.is_new_session_day is False
    # At/after open on day 1 -> new session fires exactly once.
    s1 = clock.update(pd.Timestamp("2021-07-06 13:30:00", tz="UTC"))  # 09:30 EDT
    assert s1.is_new_session_day is True
    s2 = clock.update(pd.Timestamp("2021-07-06 14:00:00", tz="UTC"))  # 10:00 EDT, same day
    assert s2.is_new_session_day is False
    # Next day, after open -> fires again.
    s3 = clock.update(pd.Timestamp("2021-07-07 13:30:00", tz="UTC"))
    assert s3.is_new_session_day is True


def test_new_session_day_uses_local_date_not_utc_date():
    # 03:00 UTC on 2021-07-07 is still 2021-07-06 23:00 EDT (previous
    # LOCAL day) -- a UTC-date-based implementation would wrongly treat
    # this as a new day; the local-date-based one must not.
    clock = SessionClock(_session_config(market_open="00:00", no_trade_before="00:00"))
    s0 = clock.update(pd.Timestamp("2021-07-06 04:00:00", tz="UTC"))  # 00:00 EDT -> new day (local 07-06)
    assert s0.is_new_session_day is True
    assert s0.local_time.date().isoformat() == "2021-07-06"
    s1 = clock.update(pd.Timestamp("2021-07-07 02:00:00", tz="UTC"))  # 22:00 EDT on local 07-06 still
    assert s1.local_time.date().isoformat() == "2021-07-06"
    assert s1.is_new_session_day is False


def test_naive_timestamp_is_treated_as_utc():
    naive = pd.Timestamp("2021-07-06 13:30:00")  # no tzinfo
    local = to_local(naive, NY)
    assert local.hour == 9 and local.minute == 30
