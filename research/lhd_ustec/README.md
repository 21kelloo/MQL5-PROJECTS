# LHD daily breakout on USTEC (SPEC.md), Dukascopy USA100 M1 bid/ask 2013-06 .. 2026-11-13, results in R

| version | trades | win % | PF | net R | 2013-19 R | 2020-26 R | max DD R | pass |
|---|---|---|---|---|---|---|---|---|
| **SL 1000 / TP 3000 pts (10 / 30 index pts), as coded** | 1,237 | 18.0 | 0.63 | -388 | -64 | -324 | 394 | no |
| SL 1000 pts, daily refresh | 2,860 | 17.8 | 0.65 | -838 | -150 | -688 | 839 | no |
| SL 10000 pts (100 / 300 index pts), as coded | 667 | 27.7 | 1.14 | +70 | +10 | +59 | 37 | yes (weak) |
| SL 10000 pts, daily refresh | 2,860 | 26.4 | 1.06 | +138 | +123 | +14 | 124 | no |

- The user's setting (1000 points on Tickmill USTEC = 10 index points) loses every year since 2018: a 10-point
  stop on NAS100 is inside normal noise plus spread, so 13 % of trades win at 2020-26 prices (25 % needed at 1:3).
- "As coded" trades little: pendings are only removed on Friday 18:00-19:00 and Monday, and nothing new is placed
  while a pending rests, so stops often sit at old levels for days.
- 100 / 300 points as coded passes the rule only just (PF 1.14; 116 trades in 2013-19, 2025 -16 R); it was not the
  user's setting and is the best of 4 readings, so it is weak evidence.
By year: run_log.txt.
