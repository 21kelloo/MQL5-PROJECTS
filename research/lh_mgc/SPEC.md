# LH (Liquidity Hunter V4.0, Gold X9 nine presets) on MGC futures: rules fixed before running (2026-11-19)

Question: does LH, unchanged, make money on CME Micro Gold futures (MGC) 2020-2026?

## Data (bought from Databento, GLBX.MDP3)
- `MGC.v.0` = continuous front contract, rolled by volume. Schemas `ohlcv-1m` (trade bars) and `bbo-1m` (best bid/ask
  at each minute). 2020-01-01 .. 2026-10-31. Not Dukascopy, not MT5.
- Rolls: where the contract changes, all earlier prices are multiplied by (first new-contract open / last old-contract
  close) so % moves stay right (ratio back-adjustment). Number of rolls is reported.
- Bid/ask bars: spread s = latest bbo-1m ask - bid known at the bar open (previous minute), at least 1 tick (0.10).
  BID bar = trade bar - s/2, ASK bar = trade bar + s/2. Minutes with no trades are missing, as in the CFD data.
- Clock: UTC -> server time (New York + 7 h), same converter as all other LH runs, so the midnight buffer and D1/H4
  fractal bars are the same as on Vantage gold.

### Amendments before any LH result (data checks only)
1. Roll ratio: the first-open / last-close ratio spanned weekends and overnight gaps at many rolls (up to 1.9 %),
   which would erase real price gaps. Changed to: new contract close / old contract close at the last minute both
   traded before the roll (second contract `MGC.v.1` bars bought for the 4 days before each roll, USD 0.42).
   Fallback to the old ratio only where no common minute exists (count reported).
2. Commission: back-adjusted prices are higher than the real ones (up to about 23 % in 2020), so a fixed 0.20 in
   adjusted prices would understate the cost. The cost per trade is recomputed after the run with the real
   (unadjusted) price: the engine runs with COMM = 0, then R_net = R_engine - COMM * fac(entry) / R1, where
   R1 = preset SL % x requested entry price (adjusted) and fac = adjustment factor at entry. COMM = 0.20 (USD 2.00 RT)
   for the pass; 0.10 and 0.30 reported as sensitivity.
3. The first bbo-1m download broke at 2021-10-12 (connection reset); the rest was fetched in chunks (USD 2.38).

## Strategy
- `goldx9.py` engine and the nine V4.0 default presets, run MINE+CAP (cap 2.5), exactly as the gold runs.
- Only instrument constants change: tick 0.10 (CME MGC) and price rounding to 0.10. Duplicate distance stays the
  same % of price as $0.05 on Dukascopy gold 2020-26 (as in the BTC test).
- Costs: commission + exchange + NFA fees = USD 2.00 per contract round trip = 0.20 price units (MGC = 10 oz).
  Swap = 0 (futures). Sensitivity reported, not used for pass: USD 1.00 and 3.00 round trip.
- Results in R (risk units, as in all LH runs). Whole-contract rounding is not modelled.

## Pass (same as the BTC test)
- PF >= 1.10 and net R > 0 over 2020-2026-10, and net R > 0 in both 2020-2022 and 2023-2026-10.
- Pass -> buy 2013-2019 and check the same rule there. Fail -> stop.
- Compared with LH on Dukascopy gold 2020-2026 (same engine) for reference only.
4. FOUND AFTER THE FIRST RESULT (disclosed): the first run (PF 0.55, FAIL) is invalid. bbo-1m contains broken quote
   snapshots (spreads up to 241,990 ticks; 10,313 bars > 50 ticks) that the builder accepted, so BID/ASK bars were
   thousands of dollars off at some minutes (e.g. the July 2026 roll), giving fake -10 to -18 R stop-outs. Found by the
   diagnostic in diag/ (stops averaged -1.77 R on MGC vs -1.01 R on gold). Fix: a quote is valid only if both bid and
   ask are within 0.5 % of the minute's traded open; otherwise the last valid spread is used. Nothing else changes.
   The first run's files are kept as results/run1_invalid_*.

## 2013-2019 check (written 2026-11-19, after the 2020-26 pass, before any 2013-19 data)
- MGC 2013-19 is too thin (2013-15: about 300 traded minutes a day vs about 1,350 now), so the check uses GC.v.0
  (full-size gold futures, same price, 0.10 tick), user-approved. Databento GLBX.MDP3 ohlcv-1m + bbo-1m,
  2013-01-01 .. 2019-12-31, built with the same builder rules (same-minute roll ratio from GC.v.1, quote check 0.5 %).
- Same engine and constants as MGC run 2. Cost = MGC cost per oz: USD 2.00 per 10 oz = 0.20 (applied after the run
  with real prices, as before); sensitivity USD 1 / 3.
- Stats on trades closed 2013-07-01 .. 2019-12-31 (first half-year warm-up).
- Pass: PF >= 1.10 and net R > 0. Also reported: R by year.
