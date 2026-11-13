# "CE 50 % model" on NQ (Instagram reel, QuantStack): rules fixed before running

Source: the reel's rule card ("from his caption and audio, coded as written").
- Range: high and low from 8:30 to 9:30 ET.
- Midpoint: the range split at 50 %.
- Entry: the first 3-minute candle after 9:30; if it closes above the midpoint, buy, and if below, sell.
- Stop: the other side of the range, trailed to each 15-minute swing.
- Exit: 4:00 PM ET.

Everything below is written before any result and is not changed afterwards.

## Data
- Dukascopy US100 one-minute BID and ASK, 2013-05-22 .. 2026-10-30, as a stand-in for NQ futures.
- UTC is converted to New York time, so daylight saving is handled.
- Bars before 8:30 are not needed. The 2015-05 .. 2018-03 overnight gap in the index data does not affect this test.
- Range, candles and swings use mid prices ((BID + ASK) / 2).

## Rules
- **Range:** M1 bars from 08:30 to 09:29, mid high and low. Skip the day if fewer than 50 of the 60 bars exist, or if
  any of the 09:30–09:32 bars is missing.
- **Signal:** the 3-minute candle from 09:30 to 09:32.
  - Its mid close above the midpoint: buy. Below: sell. Exactly equal: no trade.
- **Entry:** at the 09:33 bar open. Longs pay the ASK, shorts the BID. One trade per day.
- **Initial stop:** the range low for longs, the range high for shorts. 1 R = the distance from entry to this stop.
- **Trailing:** on 15-minute mid bars aligned to the hour (09:30, 09:45, ...):
  - A swing low is a bar whose low is below the lows of the `w` bars on each side.
  - It is known once the `w` bars after it have closed.
  - Each swing low confirmed after entry moves a long's stop up to it, if that is higher than the current stop.
  - Shorts are the mirror image, using swing highs.
- **Stop checks:** on every M1 bar, longs on the BID low and shorts on the ASK high. A gap through the stop exits at the open.
- **Time exit:** at the 16:00 bar open, or at the last bar of the day on early-close days.

## Variants (all fixed now)
| Variant | Trailing |
|---|---|
| **MAIN** | swing width w = 1 (3-bar swing) |
| W2 | swing width w = 2 (5-bar swing) |
| FIXED | no trailing: the stop stays at the other side of the range |

## Costs
The real Dukascopy spread at every tick (about 1–3 index points), nothing else.

## Periods
| Period | Role |
|---|---|
| 2021-01-01 .. 2026-10-30 | The reel's own period |
| 2013-05-22 .. 2020-12-31 | Earlier history the reel does not show |

## Reported and pass mark
- **Reported:** trades, win %, profit factor, average R, net R, R per year, max drawdown in R, R per year by calendar year, the largest single win (the reel mentions a 15 R trade), and the exit split.
- **Pass mark:** the MAIN variant has profit factor above 1.1 in both periods, is positive in at least 4 of the 6 years 2021–2026, and holds up in W2 (profit factor above 1).
