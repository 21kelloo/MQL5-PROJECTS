# Follow-up: does a fixed target or a breakeven stop help? Rules fixed before running

Question from the trader: many trades run into profit and then hit the stop. Would a fixed reward-to-risk target,
or moving the stop to breakeven, keep more of those gains?

This changes the strategy after seeing its results, so the grid is fixed here, small, and judged on both periods.
Everything else is the MAIN variant of `SPEC.md`: the 3-bar M15 swing trail, the 16:00 ET exit, Dukascopy
BID/ASK with the real spread, and 2013-05-22 .. 2026-10-30.

## Grid (12 variants)
- **Target** at 1, 1.5, 2, 3 or 5 R, or none (MAIN).
  - A long exits at the target when the BID high reaches entry + target × R; a short when the ASK low reaches entry − target × R.
- **Breakeven:** off, or on. When on, once the trade has been +1 R in favour (BID high for longs, ASK low for
  shorts), the stop moves to the entry price from the next M1 bar. The swing trail keeps working, and the stop only
  ever moves in the trade's favour.

## Order inside each M1 bar
Pessimistic: a gap through the stop, then the stop, then the target. The breakeven and best-price updates apply from the next bar.

## Also measured
**Maximum favourable excursion (MFE):** for every MAIN trade, the best R it reached before exiting. Reported as the
share of losing trades that had first reached +0.5, +1 and +2 R.

## Pass mark
A variant counts as an improvement only if it beats MAIN on both profit factor and net R in both periods, 2013–2020
and 2021–2026. If none does, MAIN stays as it is.
