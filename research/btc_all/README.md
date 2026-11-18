# BTCUSD on all strategies (SPEC.md, pre-registered)

Data: Dukascopy BTCUSD M1 bid/ask, 2020-01 .. 2026-10 (4,992 files, 3.42M bars). Cost = Dukascopy spread only.

Result: **no strategy passes** (rule: PF >= 1.10, net R > 0, and net R > 0 in both 2020-22 and 2023-26). So the 2017-19 check is not run.

| strat | n | PF | net R | pos. years |
|---|---|---|---|---|
| GS | 843 | 0.97 | -11.5 | 3/7 |
| IB | 101 | 0.77 | -4.6 | 2/7 |
| SD | 1319 | 0.76 | -197.4 | 0/7 |
| R6 | 2353 | 0.73 | -318.7 | 0/7 |
| RB | 1755 | 0.71 | -285.8 | 2/7 |
| CE50 | 1750 | 0.68 | -334.1 | 3/7 |
| NO | 1029 | 0.66 | -168.3 | 1/7 |
| AC | 1468 | 0.62 | -522.7 | 0/7 |
| DC | 317 | 0.62 | -78.2 | 1/7 |
| NM | 903 | 0.59 | -294.2 | 0/7 |
| LH | 15469 | 0.46 | -240.8 | 1/7 |
| VB | 2068 | 0.36 | -773.1 | 0/7 |

Median Dukascopy spread, % of price: 2020 1.08, 2021 0.19, 2022 0.34, 2023 0.25, 2024 0.11, 2025 0.05, 2026 0.07.
2020 losses are largely spread. Even in 2024-26 (lower spread) only CE50 is clearly positive (+74 R); that is an observation, not a pass.

Full tables: `summary_*.csv`, logs `results/log_*.txt`.
