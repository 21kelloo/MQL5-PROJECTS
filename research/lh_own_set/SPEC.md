# Liquidity Hunter, own set file, XAUUSD — pre-registered test spec

Written and committed **before any result was seen** (2026-12-06). Rules below are fixed; any later change is logged
in RESULTS.md with the reason, and the original run is kept.

## Strategy (reproduced from `EAs_2026/older_versions/lh_V2.4.mq5`, swing model only)
User's settings (verbatim from the request):
- Swing lookback 50 bars left and 50 right, timeframe M1, bid bars (MT5 charts bid).
- Stop orders exactly at the swing high (buy stop) / swing low (sell stop): `OrderPlacementDistance = 0` (default was 10).
- Trading session 03:00–21:00 Vantage server time (NY+7, i.e. UTC+2 winter / UTC+3 summer); end inclusive as in the code.
- Pending orders are NOT deleted outside the session (`DeletePendingOrdersOutsideHours = false`).
- Max 7 (`MaxOpenPositions = 7`: no new entries while 7 positions are open; no new order while 7 pending orders exist).
- SL 400 points ($4.00), TP 10,000 points ($100), trailing starts at +50 points, trailing distance 20 points.
- London breakout model OFF. Risk 5% of balance per order (compounding).

Code behaviour kept as written:
- Swing check runs once per new M1 bar (first allowed tick of the bar), on closed bars; pivot = bar 51 back; strict
  (an equal high/low in the window disqualifies). A pivot equal to the last accepted pivot is skipped.
- Duplicate guard: no new order of the same type within 1 point of an existing one.
- Order rejected if the stop price is already on the wrong side of the market (buy stop <= ask, sell stop >= bid).
- Lot = balance x 5% / (400 points x $1 per point per lot), rounded to 0.01, min 0.01, computed at placement.
- Trailing (every tick): buy: once bid - open >= 50 pts, SL -> bid - 20 pts if that is above open and above the
  current SL; sell mirrored with ask.
- Fills: buy stop when ask >= price, filled at that tick's ask; sell stop when bid <= price, at that tick's bid.
  Buy exits on bid, sell exits on ask, at the tick that crosses SL/TP (gaps fill at the worse tick price).

## Assumptions (not in the request; stated to the user before running)
- Pending expiry 23 h (EA default). Daily/weekly drawdown and profit-target limits OFF (in V2.4 their baseline is
  set once at start, so the default 3% "daily" target would stop the EA permanently after +3%).
- Start balance $10,000; max lot 100 per order; no swap (overnight holding is reported).
- Commission $6 per lot round trip (Vantage Raw ECN: $3 per side), with a $0 variant.
- Spread: Dukascopy bid + simulated spread, a random whole number of 8–11 points, redrawn each minute
  (the user's raw-account gold spread). Stress variant: Dukascopy's own ask.

## Data
Dukascopy XAUUSD tick data (bid and ask) from datafeed.dukascopy.com, hourly .bi5 files, 2020-01-01 to the last
available hour (target 2026-12-05). Not MT5, Vantage or Tickmill data. Missing hours are listed, never filled.

## Runs
1. Main: 2020-01-01 -> now, $10,000, compounding.  2. Main: 2026-01-01 -> now, fresh $10,000.
3. Randomness: (a) bootstrap of trades (10,000 paths, 5% compounding on R); (b) bootstrap of whole days (10,000);
   (c) trade-order shuffles (10,000); (d) spread re-draws (10 seeds); (e) random extra slippage 0–5 and 0–20 points
   on stop entries and stop exits.
4. Costs: commission $0 / $6; Dukascopy real ask.
5. Robustness (one setting at a time, not used to pick settings): lookback 40/60, SL 300/500, trail start 40/60,
   trail distance 15/25, entry offset +10 points (EA default).
6. Fill-model check: same rules on M1 OHLC bars instead of ticks.
7. Risk context: same trades at 1% and 2%.

## Metrics
Net %, CAGR, max drawdown (balance and equity at M1 resolution), longest time under water and number of spells over
60 days (standing 2-month recovery criterion), profit factor, win rate, avg R, trades, monthly returns, worst month.

## Verdict rule (fixed now)
"Wins" = positive net after $6 commission in run 1 AND in run 2, AND profit factor > 1.1, AND the median bootstrap
path (3b) ends positive. Drawdown and time under water are reported against the 2-month recovery criterion.
