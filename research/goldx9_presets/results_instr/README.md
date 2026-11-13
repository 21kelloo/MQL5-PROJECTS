# Order counts, server requests and hold times (instrumented re-run)

`goldx9.py` now also counts open positions and pending orders at every M1 bar open (after the EA tick), and the
server requests per day: order sends, deletions, modifications and EA closes. The counters change no decision; the
re-run's trades are identical to `results/`.

## MINE+CAP (also valid for 1X/1.5X/2X: the cap scales with the risk)
| | Mean | Median | 95 % | 99 % | Max | Share of time above 15 |
|---|---|---|---|---|---|---|
| Positions + pending orders | 16.9 | 17 | 26 | 34 | 59 | 59 % |
| Positions | 2.1 | 0 | 10 | 21 | 46 | 2 % |
| Pending orders | 14.8 | 15 | 19 | 21 | 32 | 50 % |

## Server requests per trading day
| Mean | Median | 99th percentile | Max | Days above FTMO's 2,000 |
|---|---|---|---|---|
| 83 | 65 | 346 | 732 | 0 |

## Hold times
`hold_times_MINE+CAP.csv`:
- Median 2.1 h, mean 8 h, longest 9.7 days.
- 0.7 % of trades open and close in the same minute, 1.7 % under 2 minutes, and 4.8 % under 5 minutes.
