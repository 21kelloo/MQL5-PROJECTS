# Gold X9 nine presets (Liquidity Hunter V4.0) on Dukascopy gold: rules fixed before running

Question: do the nine Gold X9 strategies, coded as in `EAs_2026/Liquidity_Hunter_V4.0.mq5` (commit 4101b36), have an
edge on gold 2008–2026, alone and together? Everything below is written before any result and is not changed afterwards.

## Data
- Dukascopy XAUUSD one-minute BID and ASK, 2008-01-01 .. 2026-10-30 (`XAUUSD_M1L_bidask.pkl`, same file as the SAPSAN
  long-history runs). Server time = New York + 7 h (Vantage clock).
- Fractal bars (D1, H4, H1) and rescan/exit bars (M15, M5, M1) are built from BID M1 bars in server time, so D1 starts at
  server midnight and H4 at 00, 04, 08 ... server.
- The first months are warm-up: a strategy can only trade once its fractal timeframe has `search + left + 2` bars.

## Presets
- Every value is read from the default inputs of the V4.0 file (`InpS1_*` .. `InpS9_*`), including the ones marked
  "(not in video)". Nothing is tuned.
- Shared settings, as in V4.0: min distance price-to-swing 0.02 %, duplicate distance 5 points (0.05), same-level block
  off, no new orders 30 minutes either side of server midnight, Monday–Friday, both directions, prop adjustments 0.
- Price and stop rounding use a 0.01 tick (Vantage XAUUSD). Broker stop and freeze levels = 0.

## Engine (as coded in V4.0, evaluated at the first tick of each bar = the M1 bar open)
At each M1 bar open, in this order:
1. **Expiry:** pending orders older than the strategy's expiry hours are deleted.
2. **Management:** at each new exit-timeframe bar, every position of the strategy is checked with the BID/ASK open:
   one-time slippage repair (SL/TP re-anchored to the fill if filled within 10 minutes), close if price is already beyond
   the stop, trailing (start/distance/max), salvage (TP pulled to price ± exit distance once the loss passes the trigger),
   break-even + lock. Distances are % of the requested entry price, as in the EA.
3. **Open-risk cap** (portfolio runs with a cap only): pending orders whose risk, added to the open positions' risk, would
   pass the cap are deleted.
4. **Entries:** at each new rescan bar (outside the midnight buffer), `MaxPending` passes of: for each side, if open
   positions of that side < `MaxPositions` place one stop order at the newest valid fractal swing, otherwise delete that
   side's pending orders. Swing search, "better order already exists", replace-the-worst at the pending limit, and the
   "price must be below a buy stop / above a sell stop" checks are as in `X9FindSwing` / `X9PlaceEntry`.
   The forming fractal bar's high/low so far counts as in MT5.

Inside each M1 bar:
- Buy stops fill when the ASK high reaches the entry (at the ASK open if it gapped through); sell stops on the BID low.
- Long stops/targets on the BID, short on the ASK. A gap through the stop or target exits at the open.
- If the stop and the target are both inside the same bar, the stop is taken (pessimistic). A position that fills inside a
  bar can be stopped or reach its target in that same bar (stop checked first).
- Positions still open on 2026-10-30 are not counted.

**Spread filter: off.** The V4.0 default (50 points = 0.50) would block most rescans in 2025–2026, when Dukascopy's
spread is above 0.50 about 80–90 % of the time, and in half of 2008–2010; that would test the filter, not the strategy.
The real spread is still paid on every trade.

## Costs
The real Dukascopy spread at every fill and exit, 0.07 commission per ounce round trip, and 0.008 % of price per
night held (both directions), as in the SAPSAN research.

## R
1 R = the stop distance at entry (SL % × requested entry price). Trade R = (exit − fill) × direction / 1 R − costs / 1 R.

## Runs
| Run | Risk per order | Cap |
|---|---|---|
| **SOLO** | each strategy on its own, in R | none |
| **MINE** | 1R = 1 % split by V4.0 weights over all nine running: S1–S8 1/8.5 % each, S9 0.5/8.5 % | none |
| **MINE+CAP** | as MINE | open risk ≤ 2.5 % |
| **INFL+CAP** | his formula at the V4.0 defaults (tiered meter 30, very-high divisor 6): risk % = 30 × weight / 6 | open risk ≤ 2.5 % |

Portfolio results are in % of the starting balance, not compounded, and ignore lot rounding (that is, an account large
enough that every share is above the minimum lot). Open risk of a position = its order risk × (fill − current stop) /
1 R on the losing side, zero once the stop is at or past the fill.

## Periods
2008-01 .. 2019-12 and 2020-01 .. 2026-10 (by trade open time).

## Reported
- SOLO per strategy and period: trades, win %, profit factor, average R, net R, R per year, max drawdown in R, positive
  years, median hold, and the exit split (target, stop, trailed/break-even stop, salvage target, other).
- Portfolios: % per year, max drawdown %, worst day % (closed trades by close date), positive years, results by year,
  and equity curves.

## Pass mark
- A strategy **passes** if its SOLO profit factor is at least 1.10 and its net R is positive in both periods.
- The **portfolio passes** if MINE+CAP is positive in both periods and its max drawdown is below 10 % (the FTMO max
  loss at these settings).
- Failures are reported in full.
