# ATR candle (SAPSAN AC, gold) with swing-trailing exits: Dukascopy bid/ask, 2008-01 .. 2026-10

Rules: `SPEC.md`, committed before any result (commit `7143dba`). Code: `ac_exits.py`. Results:
`results/summary.csv` and `results/trades.csv.gz`. CURRENT reproduces the SAPSAN AC long-history run trade for trade:
2,405 trades, +399.4 R.

| Exits | 2008–2019: PF / net R / max DD | 2020–2026: PF / net R / max DD | Win % | Median hold |
|---|---|---|---|---|
| CURRENT (0.5 % stop, 3.5 % target) | 1.13 / +170.8 / 68.1 | 1.30 / +228.6 / 41.7 | 15–17 | 17–22 h |
| SWING (M15 swing trail) | 0.95 / −28.4 / 59.2 | 1.08 / +27.3 / 32.2 | 36–38 | 1.9 h |
| SWING + breakeven at 1 R | 0.87 / −71.1 / 75.8 | 1.05 / +16.5 / 29.9 | 34–36 | 1.8 h |
| SWING + breakeven + 5 R target | 0.86 / −77.0 / 81.2 | 1.03 / +8.6 / 29.9 | 34–36 | 1.8 h |

**BrightFunded portfolio** (AC at 0.5, SD off), R per year 2013–2026 / 2021–2026:

| AC version | R per year |
|---|---|
| CURRENT | 77.8 / 126.7 |
| SWING | 67.9 / 114.7 |
| SWING + breakeven | 67.0 / 113.6 |
| SWING + breakeven + 5 R target | 66.7 / 112.8 |

## Verdict: keep the current exits
AC makes its money from the few big candles that run all the way to the 3.5 % target, which happens on 15–17 % of trades.
A 15-minute swing trail stops those trades out within about 2 hours, so only 0.4–1.5 % of trades reach the target.
Every trailing version loses money in 2008–2019 and keeps only about a tenth of the 2020–2026 profit.
