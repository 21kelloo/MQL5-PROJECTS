# Diagnostic (before running): is the MGC fail caused by how the MGC bid/ask bars were built?
Same LH engine (goldx9.py, MINE+CAP, gold costs 0.07 comm + swap), Dukascopy XAUUSD, window 2019-07-01 .. 2026-10-30
(first 6 months warm-up; stats on trades closed 2020-01-01 .. 2026-10-30).
A control: real BID and ASK bars.  B MGC-style: mid bars ((bid+ask)/2 OHLC), spread s = ASK open - BID open of the bar,
at least 0.01; BID = mid - s/2, ASK = mid + s/2.
Read: if B's PF is close to A's, the construction is not the cause; if B collapses toward 0.58, it is.

## Result A/B (2020-01 .. 2026-10): A PF 1.36 net +43.0 R; B PF 1.40 net +46.7 R -> construction is not the cause.
Also checked: MGC 1-min ranges are not larger than gold's (median 2.52 vs 2.65 bp); clocks aligned (lag-0 corr 0.91).

## Next (before running): instrument constants
C: gold B data with MGC constants (tick 0.10, rounding 0.10).  D: MGC data with gold constants (tick 0.01, rounding 0.01),
MGC commission applied after the run as in summarize_mgc.py. If C collapses / D recovers, the 0.10 rounding is the cause.
