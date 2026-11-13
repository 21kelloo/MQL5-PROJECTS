# Gold X9 nine presets (Liquidity Hunter V4.0) on Dukascopy gold, 2008–2026

Rules: `SPEC.md`, committed before any result (commit `496a749`). Code: `goldx9.py` (simulator), `summarize.py`.
Results: `results/` (trades for every run, summaries, R by year, equity curves, presets actually used).

Data: Dukascopy XAUUSD M1 BID+ASK, 2008-01-01 .. 2026-10-30, server time (New York + 7 h). The presets are read from the
V4.0 file's default inputs, including the values marked "(not in video)". Nothing was tuned.

## Checks of the simulator (2023–2024 sample)
- 1,049 sampled entries: each sits on a fractal found with separate pandas code (0 missing).
- 400 sampled trades: re-walked bar by bar with a separate plain-Python copy of the management rules. Exit time and
  price match in all 400.

## Each strategy alone (R = its stop distance; real spread, 0.07 commission, 0.008 %/night)
| Strategy | 2008–2019: trades / win % / PF / net R / max DD R | 2020–2026-10: trades / win % / PF / net R / max DD R | Pass |
|---|---|---|---|
| S1 D1 3/25 | 343 / 83 % / 2.27 / +19.8 / 3.8 | 272 / 84 % / 1.92 / +11.2 / 3.3 | yes |
| S2 D1 3/15 | 355 / 78 % / 2.36 / +98.8 / 8.7 | 214 / 76 % / 1.89 / +45.3 / 10.5 | yes |
| S3 D1 2/7 | 374 / 73 % / 2.66 / +170.0 / 8.7 | 225 / 60 % / 1.16 / +14.2 / 22.4 | yes (weak since 2020) |
| S4 H4 8/12 | 1,087 / 73 % / 2.07 / +303.8 / 10.3 | 595 / 68 % / 1.33 / +61.7 / 21.1 | yes |
| S5 H1 19/30 | 2,084 / 88 % / 1.66 / +64.7 / 6.3 | 1,141 / 87 % / 1.70 / +34.3 / 3.1 | yes |
| S6 H1 25/25 | 2,521 / 87 % / 1.53 / +37.2 / 4.3 | 1,382 / 88 % / 1.87 / +28.4 / 3.0 | yes |
| S7 H1 23/25 | 2,597 / 85 % / 1.68 / +247.6 / 15.3 | 1,413 / 86 % / 1.58 / +114.0 / 18.6 | yes |
| S8 H1 20/25 | 2,457 / 85 % / 1.58 / +203.4 / 17.5 | 1,371 / 85 % / 1.46 / +91.3 / 15.8 | yes |
| S9 H1 5/5 | 15,010 / 87 % / 1.12 / +119.5 / 33.0 | 7,983 / 88 % / 1.13 / +59.6 / 19.7 | yes (thin) |

All nine pass the mark (PF ≥ 1.10 and net R > 0 in both periods). Full table with the exit split and hold times:
`results/solo_summary.csv`; R by year: `results/solo_R_by_year.csv`.

## Portfolios (% of the starting balance, not compounded, lot rounding ignored)
| Run | 2008–2026 %/yr | Max DD % | Worst day % | Positive years | 2008–2019 %/yr | 2020–2026 %/yr (max DD) |
|---|---|---|---|---|---|---|
| MINE (1R = 1 %, no cap) | 10.2 | 6.5 | −3.8 | 19/19 | 11.8 | 7.4 (6.4) |
| **MINE+CAP 2.5 %** | **9.2** | **6.1** | **−2.7** | **19/19** | 10.7 | 6.5 (6.1) |
| INFL+CAP (meter 30, divisor 6) | 24.6 | 24.9 | −5.7 | 17/19 | 31.7 | 12.2 (24.9) |

The portfolio passes (MINE+CAP positive in both periods, max DD 6.1 % < 10 %).
INFL+CAP lost 12.7 % in 2022 and had its 24.9 % drawdown after 2020.

## Extra check, not part of the pass mark: slippage on stop exits
The pass mark above stays as decided. This only shows how sensitive each strategy is to costs the data cannot show.
Most exits are stops moved to break-even or trailed, and these fill at the exact price in the test.
Extra slippage on every stop exit (`results/slippage_check.csv`):

| Strategy | PF with 0.10 / 0.30 extra slippage, 2008–2019 | 2020–2026 |
|---|---|---|
| S9 | 1.07 / **0.98** | 1.10 / 1.03 |
| S3 | 2.52 / 2.26 | 1.12 / **1.04** |
| others | stay ≥ 1.22 at 0.30 | stay ≥ 1.22 at 0.30 |

S9's edge is about 0.008 R per trade. 0.30 of slippage per stop exit wipes it out.

## Things to know
- **The same level is entered again and again.** The duplicate check only looks at pending orders ("block same level" is
  off, as in V3/V4). So after a fill, the same swing gets a new order at the next rescan. 58.6 % of trades share their
  entry level with another trade of the same strategy, up to 17 times for S9. Example: S4's 2016 jump is four sells at
  1308.24 and 1306.53 that all hit the 7 R target on 4–5 October 2016.
- **The profit comes from small, frequent wins.** Win rates are 60–88 %. Most exits are break-even or trailed stops.
  The original stop is almost never hit on S1, S5, S6 and S9: the salvage rule takes the loss earlier.
- **Assumed values:** S1–S8 trailing, salvage exit and break-even lock use S9's values ("(not in video)"). These results
  are for those values.
- **Lot rounding:** "Mine" assumes the account is big enough that every share is above 0.01 lot. At gold ≈ 4,000 and 1R = 1 %, that is about $143k.
- **Spread filter:** it was off in the test. The V4.0 default of 50 points blocks most orders at 2025–2026 spreads.
