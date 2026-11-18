# GER40 opening-range break -> NAS100 at the New York open: rules fixed before running

The user's idea, as clarified on 2026-11-18 (SPEC.md tested a different reading and stays as it is).
Nothing below changes after the results.

## Data
Dukascopy M1 BID+ASK, GER40 and US100, Oct 2013 .. Oct 2026. Real Europe/Berlin and America/New_York clocks.

## Signal (GER40, BID)
- **Opening range:** high and low of the GER40 M1 BID bars from 09:00 Frankfurt to the end of the range. Three ranges,
  each reported separately: 09:00-09:15, 09:00-09:30, 09:00-10:00.
- **Direction:** the first M1 bar after the range whose high goes above the range high (long) or whose low goes below
  the range low (short), up to 09:25 New York.
- **Skip the day:** no break by 09:25 New York, or both sides broken inside the same first M1 bar.

## Trade (NAS100)
- Enter at the open of the 09:25 New York M1 bar: buy at the ASK, sell at the BID.
- Exit at the open of the 10:00 New York bar (30 min after the cash open) or the 10:30 bar (60 min): longs at the BID,
  shorts at the ASK. No stop, no target. The real spread is paid. No commission.
- 3 ranges x 2 exits = 6 variants. No others.

## Reported (periods 2013-10..2019 and 2020..2026-10)
- Days traded / skipped, win %, profit factor, average % per trade, t-stat, total %.
- Control: always long over the same entry and exit times.
- Also: how often NAS's 09:25 -> exit move goes the GER40 direction.

## Pass mark
In both periods: PF >= 1.10, average > 0, and average better than always long. Failures are reported in full.
