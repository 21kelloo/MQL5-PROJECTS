# Nas momentum (SAPSAN "NM") with the CE50 exits, long-only vs long+short: rules fixed before running

Question: does the Nasdaq 5-minute momentum strategy improve with the exits chosen for the CE 50 % model
(15-minute swing trail, breakeven at +1 R, 5 R target, out by 16:00 New York)? And do its shorts add anything?
Everything below is written before any result and is not changed afterwards.

## Data and clock
- Dukascopy US100 one-minute BID and ASK, 2013-10-01 .. 2026-10-30. The 2013-05 .. 2013-09 bars are used only to warm up the EMA.
- Server time = New York + 7 h (as Vantage).

## Entry (unchanged from SAPSAN NM)
- **Signal candle:** the M5 bid candle from 09:30 to 09:35 New York.
- **Direction:** close above EMA(12) of M5 closes → buy at the ask. Close below → sell at the bid (long+short runs only).
- **Timing:** entry on the first M1 bar at or after 09:35, within 10 minutes. One entry per day.
- **Stop:** 0.6 % of entry. 1 R = this distance.

## Exit sets
**CURRENT** (as in SAPSAN v4.42 NM):
- The trail starts once the best price is 0.5 R beyond entry.
- Stop = best price − 6 × ATR(14, M5; mean true range), placed only when that is at or beyond entry (profit-only), and only ever tightened.
- The best price uses M5 bid highs for longs and M5 bid lows for shorts.
- Updated at the first tick of each new M5 bar. No target, no time exit: trades can run for days and overlap.

**CE50:**
- Stop trailed to M15 swings: a bid swing low (high for shorts) with 1 bar on each side, M15 bars from 08:30 New
  York, only swings confirmed after entry. The stop only ever tightens.
- Exit at the 16:00 New York bar open. No target.

**CE50+:** CE50, plus breakeven and a target.
- Breakeven: once the trade has been +1 R in favour, the stop moves to entry from the next M1 bar.
- Target: 5 R.

## Simulation
- Stops are checked on every M1 bar: longs on the BID, shorts on the ASK. A gap through the stop exits at the open.
  The target is checked after the stop (pessimistic).
- Costs: the real spread, plus 0.008 % of price per night held. This only affects CURRENT, because the other two close the same day.

## Runs and pass mark
- 3 exit sets × 2 direction settings (long only, long+short) = 6 runs.
- Each is reported for 2013-10 .. 2020 and 2021 .. 2026-10.
- **Check:** CURRENT long-only must reproduce the SAPSAN NM long-history run (`results/m1l_US100.pkl`).
- **Pass mark:** a new exit set or adding shorts counts as an improvement only if it beats CURRENT long-only on both profit factor and net R in both periods.
  It is also reported inside the BrightFunded portfolio (NM weight 0.5).
