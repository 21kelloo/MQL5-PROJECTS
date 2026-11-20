# "LH" daily breakout (PORTIFOLIO 2.2 LHD, LiquidityHunter slot) on USTEC: rules fixed before running (2026-11-20)

Source: user's EA PORTIFOLIO_2.2_LHD.mq5 (v2.17), class LiquidityHunter, as written, with the user's settings:
USTEC only, SL 1000 points, TP 3000 points (InpLH_RRR 3), no trailing, no regime exits (hold to SL or TP).

## Logic copied from the code (broker server time = New York + 7, like Tickmill / Vantage)
- New server day Mon-Fri: reference = previous D1 bar high/low (Monday: last Friday). Monday: delete leftover pendings first.
- Orders only when the slot has nothing active (no position and no pending). Buy stop at ref high + 10 points if
  ask < ref high; sell stop at ref low - 10 points if bid > ref low. SL/TP fixed distance from the stop price.
  If something is active at the day start, it retries every minute that day and places once nothing is active.
- No OCO: the other stop stays and can also fill. Pendings are GTC and are only deleted in the Friday 18:00-19:00
  window and by the Monday cleanup, so while a pending rests no new levels are placed.
- Positions are held over nights and weekends until SL or TP.

## Points
USTEC on Tickmill has 2 decimals (point 0.01, seen in the user's reports), so 1000 points = 10.00 index points,
TP 30.00. Also reported, clearly labelled: 100.00 / 300.00 (the reading if "1000 points" meant a 0.1 point).

## Second reading of "orders above and below the daily highs and lows" (labelled, not a replacement)
Daily refresh: at each new day unfilled pendings are deleted and new stops are placed at the previous day's H/L
(open positions untouched; a new stop is placed even while a position is open). Both readings are reported.

## Data and fills
Dukascopy USA100 M1 BID+ASK (UTC -> server time), 2013-06 .. 2026-11-13; D1 from BID bars by server date.
Stops fill at the level or at a gapped open; SL/TP on BID for longs, ASK for shorts; SL and TP in the same M1 bar ->
SL (conservative). No commission (index CFD), spread from the data. Results in R (1 R = SL distance).
Pass: PF >= 1.10 over the whole period and net R > 0 in 2013-06..2019 and in 2020..2026-11.
