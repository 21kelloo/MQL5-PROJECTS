# Daily profit lock, SAPSAN 1.20 + LH 2.5X (rules: SPEC.md, commit 74c1cd5)

Trades are valued minute by minute on Dukascopy M1 BID/ASK, Oct 2013 .. Oct 2026. The baseline measured this way
gives 95.4 R/yr, against 95.7 R/yr from closed trades, which confirms the valuation.

| Variant | R/yr 2013–19 | R/yr 2020–26 | Max DD 2013–19 | Max DD 2020–26 | Locks | R given up | Pass rate 0.75 % | Funded 12 m |
|---|---|---|---|---|---|---|---|---|
| No lock | 44.8 | 141.7 | 40.8 | 32.6 | – | – | 57.8 % | 100 % |
| LOCK 3R | 44.5 | 120.7 | 40.8 | 22.3 | 461 | 137.8 | 68.6 % | 100 % |
| LOCK 5R | 47.6 | 133.7 | 40.8 | 29.1 | 124 | 53.5 | 61.1 % | 100 % |
| LOCK 8R | 44.2 | 139.6 | 40.8 | 32.6 | 17 | 17.3 | 58.4 % | 100 % |

"R given up" is what the closed trades went on to make (or lose) after the lock closed them. The worst drawdown and the
worst day are the same with or without a lock, because they happen on days that never reached the lock level.

**Pass mark** (R/yr not lower and drawdown not higher in both periods): **no variant passes**. Let the trades run.
After seeing the results: LOCK 3R gives up about 11 R/yr but raises the challenge pass rate from 58 % to 69 % and cuts
the 2020–26 drawdown from 32.6 to 22.3 R. That is a possible challenge-only setting. It was found after the fact, so it
needs a forward check before use.
