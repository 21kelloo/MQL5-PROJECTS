"""Volatility tools for SPEC_v3_volfilter.md - causal (only completed days/hours). Input: per-minute UTC minute index + bid high/low."""
import numpy as np, pandas as pd


def srv_time(utc_minutes):
    t = pd.to_datetime(np.asarray(utc_minutes, dtype=np.int64) * 60_000, unit='ms')
    return t.tz_localize('UTC').tz_convert('America/New_York').tz_localize(None) + pd.Timedelta(hours=7)


def measures(utc_minutes, h, l):
    """returns DataFrame (aligned to input rows) with ADR5, ADR14, HR24 in % of price, using completed periods only."""
    srv = srv_time(utc_minutes); f = pd.DataFrame({'h': np.asarray(h, float), 'l': np.asarray(l, float)})
    f['day'] = srv.normalize(); f['hour'] = srv.floor('h')
    dd = f.groupby('day').agg(h=('h', 'max'), l=('l', 'min')); dr = 100 * (dd.h - dd.l) / ((dd.h + dd.l) / 2)
    hh = f.groupby('hour').agg(h=('h', 'max'), l=('l', 'min')); hr = 100 * (hh.h - hh.l) / ((hh.h + hh.l) / 2)
    adr5, adr14 = dr.rolling(5).mean().shift(1), dr.rolling(14).mean().shift(1)     # shift(1): completed days only
    hr24 = hr.rolling(24).mean().shift(1)                                            # completed hours only
    return pd.DataFrame({'ADR5': adr5.reindex(f.day).values, 'ADR14': adr14.reindex(f.day).values, 'HR24': hr24.reindex(f.hour).values})
