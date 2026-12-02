# SPEC — "The Protocol" overnight-bias ORB (reel, 2026-12-03)

Pre-registered before any result. Reel: overnight range midnight NY -> NY open, 50 % line; open in the upper half ->
longs only, lower half -> shorts only; first 15-minute candle = opening range; enter the first breakout in the bias
direction only if ADX > 25 (if the first breakout fails ADX the day is invalid); ATR-based stop; target 1.5 x risk.
Close relative of SAPSAN's Night ORB (thirds, ADX > 20, 0.30 x session ATR, 3R).

## Data / costs
Same as research/fabio_orb_mnq: MNQ 1-minute 2019-05 -> 2026-11, $2 per micro round turn, 1-tick slippage on market
entries and stop exits, target at the level, conservative same-minute rule.

## Rules
- Overnight range: high/low of 00:00-09:29 ET. Bias: 09:30 open above the midpoint -> long only; below -> short only;
  exactly on it -> no trade.
- Opening range: the 09:30-09:44 ET 15-minute candle.
- Breakout: the first 15-minute candle (from the 09:45 candle, closing by 15:45 ET) that closes beyond the opening range
  in the bias direction. Only that first breakout counts: if ADX(14) of 15-minute bars (MetaTrader formula) on that
  candle is <= 25, there is no trade that day. Otherwise buy/sell at the open of the next minute.
- Target 1.5 x risk. Flat at 15:59 ET. One trade a day.
- **ATR stop (not specified in the reel; two readings, both reported, judged separately):**
  - S1 (main): 1.0 x ATR(14) of 15-minute bars (simple average, MetaTrader) on the breakout candle.
  - S2: 0.30 x the session ATR used by SAPSAN's Night ORB.
- Every trade = 1 R (fixed $ risk), costs included.

## Pass rule
PF >= 1.10 and net R > 0 in both halves, 2019-05 -> 2022-12 and 2023-01 -> 2026-11.
