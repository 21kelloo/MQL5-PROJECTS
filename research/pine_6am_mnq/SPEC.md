# 6AM+ Pending Breakout (Pine v6, as given) on CME MNQ, 1m..4H: rules fixed before running (2026-11-19)

Question: what does the Pine strategy, run raw with its own defaults, do on MNQ on each timeframe from 1 minute to 4 hours?

## Strategy = the Pine file, default inputs, nothing changed
`SixAM_Pending_Breakout_MultiRange.pine` (the user's first line "can you change this ... mql5" removed; it is not code).
Defaults: Range 1 only at 06:00 America/New_York (DST-aware), RR 1.0, SL = opposite side, max 1 trade/day, Fixed
Contracts = 1, no custom expiry. Visual/debug code does not affect trades.

Logic as Pine executes it (script runs at each bar close, orders work from the next bar):
- Range bar = first bar whose open time >= 06:00 New York that day. At its close: buy stop at its high, sell stop at
  its low (same OCA group, one fill cancels the other), each with exit SL = other side, TP = entry +/- 1 x range.
- New day (New York date of bar open changes): pending entries are cancelled at the close of the first bar of the new
  day, so they can still fill during that bar. Open positions are NOT closed at day end: they run until SL or TP.
- Script order each bar: reset day count on new day -> arm range (only if trades today < 1) -> count a new position
  (long/short started) and cancel all entries if the cap is reached -> cancel entries on new day.
- Pyramiding 0: an entry in the same direction as the open position does not fill. An opposite entry reverses
  (closes the open trade at the fill price, opens 1 contract the other way). Re-arming `strategy.exit` with the same
  id moves the open position's SL/TP to the new levels. Counts of these cases are reported.

## TradingView broker emulator (default, no bar magnifier)
- Intrabar path: if (high - open) < (open - low): open -> high -> low -> close, else open -> low -> high -> close.
- Stop orders fill at the stop price, or at the bar open if the open is already beyond it; limits at the limit price
  or the better open. After an entry fills mid-bar, its SL/TP can fill later on the same bar's path.
- Also run: the same rules with the real 1-minute path inside each bar (like TradingView's "bar magnifier").

## Data (bought from Databento, GLBX.MDP3; not Dukascopy, not MT5)
- `MNQ.v.0` ohlcv-1m (trade bars), 2019-05-01 .. 2026-11-18 (MNQ launched May 2019). Rolls: additive back-adjustment
  (point moves kept exactly, which is what $ P&L needs) using new - old close at the last minute both contracts
  traded before the roll (`MNQ.v.1` bars for the 4 days before each roll). Count of rolls/fallbacks reported.
- Timeframes: 1, 2, 3, 5, 10, 15, 30, 45, 60, 120, 180, 240 minutes, built from 1m bars in New York time with bars
  aligned to the 18:00 New York session start (as TradingView does for CME), labelled by bar start.

## Costs and results
- Raw (TradingView default: no commission, no slippage), and costed: USD 2.00 per round trip + 1 tick (0.25 = USD 0.50)
  adverse slippage on every stop fill (entries and stop-losses). MNQ = USD 2 per point.
- Per timeframe: trades, win %, PF, net USD, max drawdown USD, net per year.
- Pass (costed, and required in BOTH the TradingView-default and the 1-minute-path versions): PF >= 1.10 over the whole period, and net > 0 in
  each of 2019-05..2022-12 and 2023-01..2026-11 (same form as the LH tests; clarified before any result). 12 timeframes are tested, so one passing timeframe surrounded by failing neighbours is treated as
  likely luck.

## Amendment 1 (2026-11-19, user's instruction after the first results, not my choice)
The user says the intended strategy uses the stop loss at the middle of the range (Pine input "Stop Loss" =
"Midpoint"), and asked for take profit RR 0.5, 1.0 and 1.5. Only those two inputs change; everything else, the data,
costs and pass rule stay as above. 3 RR x 12 TF = 36 versions are tested, so a single pass is weaker evidence than
before. Midpoint = (high + low) / 2, used unrounded as Pine computes it (may sit half a tick off the grid).
The first run (Opposite Side, RR 1.0) stays reported in README.md.

## Amendment 2 (2026-11-19, user's instruction after amendment-1 results): longs only
Same as amendment 1 (midpoint SL, RR 0.5/1.0/1.5, all TFs) but only the buy stop is armed (the sell stop and its
exit are never placed). Not an input of the Pine file. NQ rose strongly over the test period, so longs-only
partly earns market drift; this is reported next to the both-sides results, not as a separate discovery.
