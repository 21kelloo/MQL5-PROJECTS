# GER40 opening direction -> NAS100 trade: rules fixed before running

**Idea (the user's):** trade NAS100 in the direction GER40 moved at its open, and close after 30 or 60 minutes.
Everything below is written before any result and is not changed afterwards.

## Data
- Dukascopy GER40 (DEUIDXEUR) and US100 (USATECHIDXUSD) M1 BID+ASK, 2013-10 .. 2026-10.
- Times use real local clocks (Europe/Berlin and America/New_York), so the few weeks a year when US and EU daylight
  saving differ are handled correctly.
- Days: Monday to Friday, when both markets have the needed bars.

## Facts measured first (no trading)
1. **Same direction at the same time:** how often the NAS100 move from 09:00 to 09:30 and to 10:00 Frankfurt has
   the same sign as the GER40 move over the same window. This is the "duplication" the user saw.
2. **Prediction:** how often NAS100's move *after* the GER40 window has the same sign as GER40's window move.
   - Baseline: the share of up moves in the same NAS100 window (the market drifts up).

## Trades (6 variants, no others)
- **Signal:** sign of the GER40 BID move from the 09:00 Frankfurt open to the end of the window (09:30 or 10:00
  Frankfurt). Up → buy NAS100, down → sell.
- **A, at the same time:** enter NAS100 at the end of the GER40 window, at the next minute's open (ASK for buys, BID
  for sells). Hold 30 or 60 minutes. Windows 30 and 60 minutes × holds 30 and 60 minutes = 4 variants.
- **B, at the New York open:** signal = the GER40 move 09:00 → 10:00 Frankfurt. Enter NAS100 at 09:30 New York,
  hold 30 or 60 minutes = 2 variants.
- **Exits:** at the open of the exit minute (BID for buys, ASK for sells). No stop or target, as in the idea.
  Real spread paid, no commission.
- **Results in %** of the NAS100 price per trade (no stop, so no R).
  - Net profit factor, win rate, average % per trade, t-statistic.

## Controls
- **Same window, always long:** the "market drift" baseline for each variant.
- **Same window, using NAS100's own move:** a variant only counts as new if the GER40 signal beats both of these.

## Periods and pass mark
- **Periods:** 2013-10..2019 and 2020..2026-10.
- **A variant passes if, in both periods:**
  - its net profit factor is ≥ 1.10;
  - its average trade is positive;
  - its average trade beats the always-long baseline.
- Results are reported for all variants, including failures.
