# SAPSAN range breakout on forex — EUR/USD, GBP/USD, USD/JPY

Rules, grid and selection fixed in [SPEC.md](SPEC.md) before any test. Code: `fxrb.py`. Data: Dukascopy one-minute
BID/ASK (EUR/USD, GBP/USD 2020-01 → 2026-10; USD/JPY 2013-01 → 2026-11-13). Spread in every fill + $7/lot commission.
Two ranges (server time = NY+7): **LON** 08:00–11:00 (SAPSAN default) and **ASIA** 00:00–08:00; close at 18:00.
12 SL/TP variants each, chosen on in-sample (plateau rule), judged on out-of-sample.

## Verdict

| Pair | Range | Chosen in-sample | IS PF / net R | OOS PF / net R | Result |
|---|---|---|---|---|---|
| EUR/USD | LON | none eligible (best IS PF 1.07) | — | — | FAIL |
| EUR/USD | ASIA | none eligible (best IS PF 0.97) | — | — | FAIL |
| GBP/USD | LON | opposite SL, no TP | 1.11 / +42 | 0.99 / −2 | FAIL |
| GBP/USD | ASIA | none eligible (best IS PF 1.03) | — | — | FAIL |
| USD/JPY | LON | none eligible (best IS PF 1.04) | — | — | FAIL |
| **USD/JPY** | **ASIA** | **opposite SL, no TP** | **1.13 / +74** | **1.24 / +140** | **PASS** |

IS/OOS: EUR/USD and GBP/USD 2020-01 → 2023-06 / 2023-07 → 2026-10; USD/JPY 2013–2019 / 2020 → 2026-11-13.
All 72 variants with their in-sample and out-of-sample numbers are in `results/all_variants.csv` (nothing hidden).

## USD/JPY Asian-range breakout (the one that passed)
Range 00:00–08:00 server (17:00–01:00 NY, the Tokyo session), buy stop at the high, sell stop at the low, first fill
cancels the other, stop loss at the other side, no take profit, close at 18:00 server (11:00 NY).

| | trades | win % | PF | net R | avg R | max DD R |
|---|---|---|---|---|---|---|
| IS 2013–2019 | 1,675 | 47.8 | 1.13 | +74 | +0.044 | 22.7 |
| OOS 2020–2026-11 | 1,700 | 48.6 | 1.24 | +140 | +0.083 | 24.9 |

By year (net R): 2013 +45.6, 2014 +4.4, 2015 +13.5, 2016 +3.2, 2017 +12.9, 2018 +10.4, **2019 −15.9**, 2020 +36.1,
2021 +18.5, 2022 +34.0, 2023 +9.6, 2024 +13.6, 2025 +24.0, 2026 +4.6 (to 13 Nov). 13 of 14 years positive.
Longs +163 R, shorts +51 R. Typical stop 40 pips (10 %–90 %: 19–86 pips). 2,565 exits at 18:00, 810 at the stop loss.
Longest losing run 12 trades.

Robustness:
- Neighbouring variants also hold up: with the opposite SL, TP 1.5R / 2R / 3R pass both periods too (OOS PF 1.16–1.22),
  and midpoint SL with no TP gives IS 1.10 / OOS 1.22. The result does not depend on one exact setting.
- **Sensitive to costs.** Extra slippage per round trip on top of the Dukascopy spread and $7 commission:
  0.5 pip → IS PF 1.08 / OOS 1.19; 1 pip → 1.04 / 1.15; 2 pips → 0.95 / 1.08. It needs a raw-spread account and clean fills.
- Edge is small per trade (about +0.06 R on average) but frequent (about 245 trades a year): roughly +15 R a year with a
  25 R maximum drawdown over 14 years. At 0.25 % risk that is about +4 % a year with a 6 % drawdown.
- Checked by hand against the raw minute data (2022-02-11 short, time exit; 2024-01-22 long, stop loss): levels, fills
  with spread, stop and exit times are correct.

## Why the others failed
- The SAPSAN London-open range (08:00–11:00 server) has no edge on any of the three pairs. It was designed for the DAX and Nasdaq.
- GBP/USD London passed in-sample by a hair (PF 1.11) and was flat out-of-sample (0.99).
- Midpoint stops lose on almost every pair/range.

## Running it in MT5
`EAs_2026/RangeBreakout_Duo.mq5` can already run it: slot symbol `USDJPY`, Range start `00:00`, Range end `08:00`,
Close `18:00`, SL `SL_OPPOSITE`, TP_RR `0`, both directions, and set `InpMaxLateMin` so orders are placed at 08:00.
Check the broker's server time is NY+7 and run the Strategy Tester (real ticks) before going live.

## Amendment 1 — no OCO (both orders stay live)
Each order fills at most once a day; with the opposite-side stop this is a stop-and-reverse. Same grid, same selection, same pass rule.
Results: `results_nooco/` (all 72 variants in `all_variants.csv`).

| Pair | Range | Chosen in-sample | IS PF / net R | OOS PF / net R | Result |
|---|---|---|---|---|---|
| EUR/USD | LON / ASIA | none eligible | — | — | FAIL |
| GBP/USD | LON / ASIA | none eligible | — | — | FAIL |
| USD/JPY | LON | none eligible | — | — | FAIL |
| USD/JPY | ASIA | opposite SL, no TP | 1.15 / +99 (2,046 trades) | 1.18 / +137 (2,129 trades) | PASS |

Compared with OCO on USD/JPY Asia (same SL/TP):

| | OCO | no OCO |
|---|---|---|
| OOS PF / net R | 1.24 / +140 | 1.18 / +137 |
| OOS max drawdown | 24.9 R | 26.2 R |
| Worst day | −1.2 R | −2.2 R (207 days at about −2 R) |

The extra second-order (reversal) trades on their own: IS 371 trades, PF 1.22, +24.8 R; **OOS 429 trades, PF 0.98, −3.4 R**.
They added nothing after 2019, only more trades, costs and two-loss days. **Keep OCO.** No OCO does not rescue any of the failing pairs either.
