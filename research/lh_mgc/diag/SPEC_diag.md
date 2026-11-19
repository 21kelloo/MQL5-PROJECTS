# Diagnostic (before running): is the MGC fail caused by how the MGC bid/ask bars were built?
Same LH engine (goldx9.py, MINE+CAP, gold costs 0.07 comm + swap), Dukascopy XAUUSD, window 2019-07-01 .. 2026-10-30
(first 6 months warm-up; stats on trades closed 2020-01-01 .. 2026-10-30).
A control: real BID and ASK bars.  B MGC-style: mid bars ((bid+ask)/2 OHLC), spread s = ASK open - BID open of the bar,
at least 0.01; BID = mid - s/2, ASK = mid + s/2.
Read: if B's PF is close to A's, the construction is not the cause; if B collapses toward 0.58, it is.
