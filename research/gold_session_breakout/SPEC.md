# Gold Session Breakout: rules fixed before running

This is the trader's template made mechanical. Everything below is written before any result and is not changed afterwards.

## Data
- Dukascopy XAUUSD one-minute BID and ASK, 2020-01-01 .. 2026-10-30.
- The H4 bias bars are built from the same M1 data.

## Clock
The template says "GMT+2" for the sessions and "server time" for the exit. Vantage-style server time is GMT+2 in
winter and GMT+3 in summer (New York + 7 h), so both readings are run:
- **SRV**: all times in server time (New York + 7 h). This is how an EA on that server would run.
- **GMT2**: all times at a fixed UTC+2.

## Range
- Range bars: M1 bars whose open time is from 03:05 up to, but not including, 06:05.
- Range high and low use BID prices, as the chart shows.
- Skip the day if more than 30 of the 180 range minutes are missing.

## Orders
- At 06:05: a buy stop at the range high and a sell stop at the range low.
  - The buy stop triggers when the ASK reaches the level; the sell stop when the BID reaches it.
  - A fill is at the level, or at the bar's open if price gaps through it.
  - If price is already beyond a level at 06:05, that side fills at the 06:05 open.
- Once one side fills, the other is cancelled. One trade per day.
- Added before the first run: if both levels are touched inside the same minute bar (no bias filter only), the side
  whose level is nearer that bar's open is taken.
- Unfilled orders are cancelled at 18:55.

## Bias (H4 structure)
- Swing points are Williams fractals on H4 BID bars: a high above the 2 bars on each side, or a low below the 2 bars on each side.
- A swing point is known only once the 2 bars after it have closed.
- At 06:05, using only confirmed swings:
  - **Bullish:** the last swing high is above the one before, and the last swing low is above the one before. Buy stop only.
  - **Bearish:** both are lower. Sell stop only.
  - **Ranging (anything else):** no trade that day.
- A control run without the bias filter (both orders every day) is also reported.

## Exit
- Stop loss: 1 % of the entry price, from the fill. Longs exit on the BID, shorts on the ASK, checked on every M1 bar.
  A gap through the stop exits at the open.
- Otherwise the trade closes at the open of the 18:55 bar.
- No take-profit, no trailing, no partial exits.
- High-impact news is not filtered.

## Costs
The real spread at every tick plus 0.07 per round trip commission. No financing, because every trade closes the same day.

## Reported
- For each clock (SRV, GMT2) and bias setting (H4 structure, none): trades, win %, profit factor, average R, net R,
  R per year, max drawdown in R, positive years out of 7, and the exit split between stop and time.
- 1 R = the 1 % stop. At 1 % account risk per trade, 1 R = 1 % of the account.
- Pass mark: profit factor above 1.1 and at least 5 of 7 years positive with the bias filter, for both clocks.
