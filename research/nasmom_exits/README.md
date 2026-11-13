# Nas momentum (SAPSAN NM): current exits vs CE50 exits, long-only vs long+short

Rules: `SPEC.md`, committed before any result (commit `0f406ef`). Code: `nm_exits.py`. Results:
`results/summary.csv` (with short-only rows) and `results/trades.csv.gz`.

Data: Dukascopy US100 M1 BID+ASK, 2013-10 .. 2026-10. The CURRENT long-only run reproduces the SAPSAN NM long-history
run trade for trade: 1,729 trades, +166.0 R.

## Strategy on its own (R = the 0.6 % stop)
| Exits | Directions | 2013-10..2020: PF / net R / max DD | 2021..2026-10: PF / net R / max DD | Median hold |
|---|---|---|---|---|
| CURRENT | long only | 1.13 / +55.5 / 29.5 | 1.30 / +110.5 / 16.0 | about 5–6 h |
| CURRENT | long+short | 1.11 / +93.5 / 49.5 | 1.16 / +121.1 / 31.7 | about 5 h |
| CE50 | long only | 1.14 / +42.2 / 16.8 | 1.27 / +73.3 / 11.9 | about 2 h |
| CE50 | long+short | 1.15 / +83.2 / 27.7 | 1.19 / +105.4 / 24.4 | about 1.7 h |
| CE50+ | long only | 1.15 / +43.7 / 16.5 | 1.23 / +59.4 / 11.4 | about 1.8 h |
| CE50+ | long+short | 1.14 / +78.2 / 26.3 | 1.17 / +90.5 / 25.0 | about 1.5 h |

**Shorts on their own:**

| Exits | 2013–2020 | 2021–2026 |
|---|---|---|
| CURRENT | PF 1.09, +38.0 R | PF 1.03, +10.6 R |
| CE50 | PF 1.15, +41.1 R | PF 1.11, +32.1 R |
| CE50+ | PF 1.13, +34.5 R | PF 1.12, +31.1 R |

## Inside the BrightFunded portfolio (NM at weight 0.5, SD off)
| NM version | 2013–2026 R/yr | Max DD | Sharpe | 2021–2026 R/yr | Max DD | Sharpe |
|---|---|---|---|---|---|---|
| CURRENT long only (now) | 77.8 | 42.4 | 1.78 | 126.7 | 35.7 | 2.79 |
| CURRENT long+short | 79.7 | 48.5 | 1.81 | 127.6 | 36.1 | 2.79 |
| CE50 long only | 75.9 | 43.3 | 1.74 | 123.5 | 35.6 | 2.71 |
| CE50 long+short | 78.7 | 45.6 | 1.78 | 126.3 | 34.4 | 2.72 |
| CE50+ long only | 75.4 | 43.3 | 1.74 | 122.3 | 35.0 | 2.71 |
| CE50+ long+short | 77.9 | 45.6 | 1.77 | 125.0 | 34.4 | 2.72 |

## Verdict
- **No change passes** (better profit factor and net R than CURRENT long-only in both periods).
- **The CE50 exits cut NM's drawdown roughly in half, but also cut its return.** For long-only, 2021–2026 net R falls from +110 to +73 (CE50) or +59 (CE50+).
  NM's profit comes from trades held for hours or overnight, and the 16:00 exit and swing trail cut them short.
- **Shorts are weak with the current multi-day exits** (PF 1.03 in 2021–2026). With the intraday CE50 exits they are positive in both periods (PF 1.15 / 1.11).
  A "current exits for longs, CE50 exits for shorts" rule would be a choice made after seeing these results, so it would need its own forward test.
- **Inside the portfolio all six versions are within ±2.5 R/yr of each other.** The current NM (long only) is as good as any of them.
