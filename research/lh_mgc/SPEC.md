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
