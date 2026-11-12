# MO4 (SMA-20 trend EA, H4): rules fixed before running

This is the EA documentation made mechanical. The document gives no stop distance and no entry timing, so a fixed
grid was agreed with the trader. Everything below is written before any result and is not changed afterwards.

Two points from the document itself:
- "Ask > Bid for buys" is always true, so it filters nothing.
- A 2-hour maximum hold on an H4 strategy means a trade never lives longer than half a bar.

## Data and clock
- Dukascopy one-minute BID and ASK, 2020-01-01 .. 2026-10-30.
- Markets: XAUUSD, EURUSD, GBPUSD, USDJPY, US100, GER40, US500.
- Server time = New York + 7 h. H4 bars start at 00, 04, 08, 12, 16 and 20 server time.

## Points
"Points" is taken as the usual MT5 point size for each market:

| Market | Point |
|---|---|
| EURUSD, GBPUSD | 0.00001 |
| USDJPY | 0.001 |
| XAUUSD | 0.01 |
| US100, GER40, US500 | 0.1 |

So 200 points is 20 pips on forex, $2 on gold and 20 index points on the indices.

## Entry
- At the first minute of every new H4 bar, if no position is open and the daily loss limit has not been hit:
  - buy at the ASK if the BID open is above the SMA(20) of the last 20 completed H4 BID closes;
  - sell at the BID if it is below.
- One position at a time.

## Exit
- **Stop loss:** a fixed distance from entry of 100, 200 or 400 points. These are the three grid values.
- **Take-profit:** 3 × the stop distance.
- **Trailing stop:** once the trade is in profit, the stop follows 200 points behind the best price (BID high for
  longs, ASK low for shorts). It only moves in the trade's favour and only tightens the stop.
- **Time exit:** at the open of the first minute bar 120 minutes or more after entry.
- **Daily loss limit:** 1 % per day. With 1 R = the stop at 1 % risk, no new trade opens once the day's closed result is −1 R or worse (server day).

**Order of checks inside each minute bar** (pessimistic):
1. A gap through the stop exits at the open.
2. The stop.
3. The take-profit.
4. The trailing update from the bar's best price, used from the next bar.

## Costs
- The real spread at every tick.
- Commission per round trip in price units:

  | Market | Commission |
  |---|---|
  | EURUSD, GBPUSD | 0.00007 |
  | USDJPY | 0.007 |
  | XAUUSD | 0.07 |
  | Indices | 0 |

- Financing: 0.008 % of price per night held.

## Reported
- Per market and stop: trades, win %, profit factor, average R, net R, R per year, max drawdown in R, positive years
  out of 7, and the exit split (stop, trail, target, time).
- The document's claimed results, for comparison: win rate 40 %, profit factor 1.81, max drawdown 10 %.
- Pass mark per market: profit factor above 1.1 and at least 5 of 7 years positive, for at least 2 of the 3 stop sizes.
