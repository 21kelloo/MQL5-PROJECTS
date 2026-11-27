# SPEC — "Beat the Markets Strategy Guidebook" (Jarrod Goodwin, thetransparenttrader.com)

Pre-registered before any result was seen. Rules are taken from the guidebook (attached by Elyse, 2026-11-27).
Where the guidebook is unclear, the interpretation chosen here is fixed below and will not be changed after the results.

## Data (Dukascopy only)
- USD/JPY: Dukascopy one-minute BID+ASK candles, 2013-01-01 → 2026-11-13 (already downloaded from the Dukascopy datafeed).
- EUR/USD: Dukascopy hourly BID+ASK candles, 2003-08 → 2026-10 (to be downloaded from the public Dukascopy datafeed,
  free). If the download fails, strategy 1 is run on Dukascopy EUR/USD one-minute data 2020-01 → 2026-10 only, and that
  is stated in the results. No other data source is used.
- The guidebook used Oanda data in MultiCharts. Our numbers are not expected to match its numbers exactly.

## Common rules
- Time zone: New York (America/New_York, daylight saving handled). Trading day ("session") = 17:00 → 17:00 NY,
  labelled with the date on which it ends. Sessions ending on Saturday or Sunday are dropped, so there are 5 daily bars per week
  (the Sunday-evening open belongs to Monday's bar), as the guidebook requires.
- Daily bars and chart levels use BID prices. Fills: buy at ASK, sell at BID. Entry stop orders trigger when the BID
  crosses the level; a long fills at max(level, bid open of that bar) + that bar's opening spread; a short fills at
  min(level, bid open). Long stop loss: BID ≤ SL, fill min(SL, bid open). Short stop loss: ASK ≥ SL, fill max(SL, ask open).
  If an entry and the stop loss fall inside the same data bar, the stop loss is assumed hit (conservative).
- Costs: the Dukascopy spread is in every fill. Results are shown with no commission and with $7 per 100k lot
  round turn (0.7 pip on EUR/USD; 0.007 × price pips on USD/JPY, about 1 pip at 150). **The pass test uses the $7 version.**
- One position at a time per strategy. Size: fixed 1 lot, results in pips and in R.
- R: strategy 1 = 200 pips; strategy 2 = distance from the fill to the stop loss; strategy 3 = 150 pips.
- **Pass rule: profit factor ≥ 1.10 and net > 0 in both period A and period B (with $7 commission).**

## Strategy 1 — EUR/USD outside daily bar (long only)
- Setup (completed daily bar t): high > high(t−1), low < low(t−1), close < low(t−1).
- Entry: buy at the open of the next session (first hourly bar at 17:00 NY, ASK open). A Friday setup is entered at
  the Sunday open, which is the same rule.
- Stop loss 200 pips below the entry price.
- Exit: at each later daily close (17:00 NY), if the BID close is above the entry price, sell at the open of the next session.
  Otherwise hold. The stop loss is checked on every hourly bar.
- The guidebook says "(Also see days of the week below)", but no day-of-week rule appears anywhere in the document.
  **No day filter is applied.**
- A setup while a trade is open is ignored. A setup on the bar whose close triggers an exit is taken (enter at the same open).
- Periods: A = 2010-01 → 2019-12 (the guidebook's own test years); B = 2020-01 → 2026-10 (after the guidebook).
  2003-08 → 2009-12 is shown for information only.

## Strategy 2 — USD/JPY Kangaroo Tail (basic and improved, judged separately)
- Bars 1, 2, 3 = three consecutive completed daily bars. Long setup: low2 < low1 and low2 < low3.
  Short setup: high2 > high1 and high2 > high3.
- During the next session (bar 4) only: long = buy stop at high3, stop loss at low3; short = sell stop at low3, stop loss at high3.
  If both setups exist, both orders are placed and the first one filled cancels the other.
- An unfilled order is cancelled at the end of bar 4. Exit at the end of the session: the close of the 16:59 NY minute bar.
- Improved version (guidebook's "modifications"): skip the long if (close3 − close2) / close2 > 0.5 %; skip the short if
  (close2 − close3) / close2 > 0.5 %; no trades when bar 4 (the trading day) is a Friday.
- Periods: A = 2013-01 → 2020-09 (inside the guidebook's test years); B = 2020-10 → 2026-11-13 (after the guidebook).

## Strategy 3 — USD/JPY (two) hourly breakout
- Previous session (17:00 → 17:00) closed above its open: long only; closed below its open: short only; equal: no trade.
- Level: the highest BID high (long) or lowest BID low (short) from 17:00 to 21:29 NY of the new session.
- Stop order at that level, valid only for the 21:30 → 23:29 NY minute bars; cancelled if not filled.
- Stop loss 150 pips from the fill. Exit at 16:50 NY (open of the 16:50 minute bar) the next day.
- Periods: A = 2013-01 → 2018-12 (inside the guidebook's development + out-of-sample years); B = 2019-01 → 2026-11-13
  (after the guidebook).

## Reported for every strategy and period
Trades, win %, profit factor, net pips, net R, average pips per trade, maximum drawdown in R, results per year,
the average spread paid at entry, and the guidebook's own figures where the years overlap (as a sanity check of the coding).
No parameter is optimised. Any later variant will be a new, separately labelled amendment.
