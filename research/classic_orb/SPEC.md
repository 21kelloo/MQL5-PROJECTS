# Classic opening range breakout on NQ: rules fixed before running

The plain "original" ORB, no filters. Everything below is written before any result and is not changed afterwards.

## Data
Dukascopy US100 M1 BID+ASK, 2013-05-22 .. 2026-10-30, New York time.

## Rules
- **Opening range:** high and low of the first N minutes after 09:30 New York, using mid prices. N = 5, 15 or 30 (three variants).
- **Orders:** at the end of the range, a buy stop at the range high and a sell stop at the range low.
  - The buy stop fills when the ASK reaches the high, the sell stop when the BID reaches the low, or at the bar open if price gaps through.
  - The first fill cancels the other order. One trade per day.
- **Stop:** the other side of the range. 1 R = the range size plus the fill difference.
- **Exit:** at the 16:00 bar open. No target.
- **Same-bar ambiguity:** if one M1 bar touches both range edges before a fill, the trade counts as a full stop-out (−1 R), which is pessimistic.
- **Costs:** the real Dukascopy spread at every tick.

## Reported
- Per variant: profit factor, net R and R per year for 2013–2017, 2018–2021 and 2022–2026, and the result per calendar year.
- The same at mid prices with no cost, to separate the edge from its cost.
