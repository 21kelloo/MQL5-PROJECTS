# Beat the Markets guidebook — 3 FX strategies tested

Source: "Beat the Markets Strategy Guidebook" (Jarrod Goodwin, thetransparenttrader.com), attached by Elyse.
Rules and interpretation fixed in [SPEC.md](SPEC.md), committed before any test. Code: `btm.py`. Data: **Dukascopy**
BID/ASK only (USD/JPY one-minute 2013-01 → 2026-11-13; EUR/USD see strategy 1). Fixed 1 lot, spread paid on every fill.
Pass rule: **PF ≥ 1.10 and net > 0 in both periods, after $7/lot commission.** PF and net are in pips (fixed lot, like the guidebook).

## Verdict

| Strategy | Period A (guidebook years) PF / net pips | Period B (after the guidebook) PF / net pips | Result |
|---|---|---|---|
| 1. EUR/USD outside day (long) | not available (see below) | 1.39 / +395 (49 trades, 2020-01 → 2026-10) | **Not proven** (one period only) |
| 2a. USD/JPY Kangaroo Tail, basic | 1.05 / +505 (509 trades) | 0.95 / −474 (386 trades) | **FAIL** |
| 2b. USD/JPY Kangaroo Tail, improved | 1.49 / +2,165 (308 trades) | 1.03 / +125 (207 trades) | **FAIL** |
| 3. USD/JPY 2-hour breakout | 1.24 / +2,029 (448 trades) | 1.02 / +282 (603 trades) | **FAIL** |

Periods: S2 A = 2013-01 → 2020-09, B = 2020-10 → 2026-11-13. S3 A = 2013 → 2018, B = 2019 → 2026-11-13.

The two USD/JPY strategies worked in the years the author built them on and went flat afterwards. That is the usual
sign of a strategy fitted to its own test period (the "improved" filters were also chosen on that same data).

## Coding check against the guidebook (years that overlap)
Trade counts per year are close to the guidebook's, so the rules are coded the same way. The pips are lower because we
pay the real spread and the guidebook used Oanda data with no costs.

| Year | S2 basic: guidebook trades / pips | ours | S2 improved: guidebook | ours | S3: guidebook | ours |
|---|---|---|---|---|---|---|
| 2013 | 70 / +364 | 70 / +108 | 36 / +871 | 35 / +548 | 57 / +383 | 67 / +293 |
| 2014 | 65 / +203 | 65 / +234 | 48 / +304 | 44 / +351 | 74 / +1,076 | 81 / +684 |
| 2015 | 74 / −379 | 67 / −420 | 48 / −29 | 38 / +211 | 66 / +159 | 80 / +246 |
| 2016 | 72 / +654 | 67 / +134 | 43 / +580 | 35 / +274 | 66 / +847 | 84 / +307 |
| 2017 | 63 / +362 | 64 / +251 | 39 / +479 | 37 / +453 | 46 / +296 | 57 / +343 |
| 2018 | 68 / +322 | 68 / +279 | 52 / +265 | 47 / +309 | 69 / +720 | 79 / +499 |
| 2019 | 65 / +91 | 65 / −18 | 46 / +102 | 42 / −57 | — | — |

(Guidebook yen per lot ÷ 1,000 = pips. Our pips here are before commission.) The improved version has 10–20 % fewer
trades in some years than the guidebook; its Friday rule may be read differently by the author (we skip trades when
the trading day is a Friday, as fixed in the SPEC). S3 has 10–20 % more trades than the guidebook in every year.

## Details

### 2a. Kangaroo Tail, basic
| | trades | win % | PF | net pips | avg pips | max DD (R) |
|---|---|---|---|---|---|---|
| A, $7 | 509 | 47.3 | 1.05 | +505 | +0.99 | 6.9 |
| B, $7 | 386 | 49.0 | 0.95 | −474 | −1.23 | 13.9 |

### 2b. Kangaroo Tail, improved
| | trades | win % | PF | net pips | avg pips | max DD (R) |
|---|---|---|---|---|---|---|
| A, $7 | 308 | 53.9 | 1.49 | +2,165 | +7.03 | 5.6 |
| B, $7 | 207 | 46.4 | 1.03 | +125 | +0.60 | 13.6 |

By year after commission (pips): 2019 −89, 2020 +151, 2021 +60, 2022 −385, 2023 −92, 2024 −11, 2025 +126, 2026 +565.

### 3. Two-hour breakout
| | trades | win % | PF | net pips | avg pips | max DD (R) |
|---|---|---|---|---|---|---|
| A, $7 | 448 | 50.0 | 1.24 | +2,029 | +4.53 | 4.4 |
| B, $7 | 603 | 50.7 | 1.02 | +282 | +0.47 | 14.3 |

By year after commission (pips): 2019 −321, 2020 +84, 2021 +643, 2022 −30, 2023 +18, 2024 +58, 2025 +150, 2026 −320.

### 1. EUR/USD outside day (long only)
Dukascopy's EUR/USD hourly history (needed for 2010–2019) could not be downloaded: the Dukascopy datafeed answered
"Too Many Requests" and let through about one file per ten minutes (558 files needed). As fixed in the SPEC, the test
uses the Dukascopy EUR/USD one-minute data we already have, 2020-01 → 2026-10, which is all after the guidebook's years.

| 2020-01 → 2026-10 | trades | win % | PF | net pips | avg pips | max DD (R) |
|---|---|---|---|---|---|---|
| no commission | 49 | 87.8 | 1.43 | +429 | +8.75 | 2.9 |
| $7 / lot | 49 | 81.6 | 1.39 | +395 | +8.05 | 3.0 |

By year after commission (pips): 2020 +252, 2021 +170, 2022 −374, 2023 −33, 2024 +309, 2025 −173, 2026 +243.
Positive after the guidebook, but on only 49 trades (about 7 a year): three stop-loss-sized losses (−200 pips each) decide a year.
The guidebook's own 2010–2019 result (88 trades, 87.5 % win, +23.6 pips per trade) is about three times ours per trade
(+8 pips, which is only +2.0 R in 7 years at the 200-pip stop, after a 2.9-pip average spread at the 17:00 NY open, where Dukascopy's spread is widest).
It cannot pass the two-period rule until 2010–2019 is tested on Dukascopy data.

## Notes
- Fills: stop entries trigger on the BID crossing the chart level, longs fill at the ask; stops at the exact level or the
  gap price. If entry and stop loss fall in the same minute bar, the stop loss counts as hit.
- In R, strategy 2's risk varies (bar 3's range), so net R and net pips can have different signs; the pass test uses pips.
- Files: `results/summary_*.csv`, `results/*_by_year.csv`. Trade lists are kept locally (not committed).
