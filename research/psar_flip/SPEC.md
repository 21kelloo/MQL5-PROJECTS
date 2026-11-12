# Parabolic SAR flip stop-order strategy: rules fixed before running

The trader's own description: when PSAR flips, place a stop order in the new direction beyond the first candle of
the new trend. Filters: tick velocity, ATR, trend, and entries only between 04:00 and 18:00 GMT. Risk 1 % per
trade, stop 40 pips, target 400 pips, and a stop that trails once the trade is in profit (trailing starts at 10 or
6 pips, steps of 1 pip). The market, timeframe and filter settings were not given ("all possible"), so a fixed
grid is tested. Everything below is written before any result and is not changed afterwards.

## Data
Dukascopy one-minute BID and ASK, 2020-01-01 .. 2026-10-30, all times UTC (= GMT).

| Market | Pip |
|---|---|
| EURUSD | 0.0001 |
| GBPUSD | 0.0001 |
| USDJPY | 0.01 |
| XAUUSD | 0.10 (40-pip stop = $4) |
| XAUUSD | 0.01 (40-pip stop = $0.40, about the median spread; included because "all possible" was asked) |
| US100 | 1 point |
| GER40 | 1 point |
| US500 | 1 point |

Timeframes: M1, M5, M15, M30, H1, H4. Bars are built from the M1 data and aligned to UTC.

## Signal
- PSAR(0.02, 0.2), standard Wilder calculation on the timeframe's BID high and low.
- A flip bar is the first bar whose PSAR is on the other side of price (the first candle of the new trend).
- At the close of the flip bar:
  - up flip: a buy stop at that bar's ASK high;
  - down flip: a sell stop at that bar's BID low.
- The order is placed only if the flip bar closes between 04:00 and 18:00 UTC.
- The order is cancelled if it has not filled by 18:00 UTC, or if PSAR flips again first. If that new flip passes
  the filters, it places its own order.
- One position at a time. Flips while a position is open are ignored.

## Filters
Each one is checked on the flip bar.

| Filter | Long needs | Short needs |
|---|---|---|
| Trend | BID close above EMA(200) | BID close below EMA(200) |
| ATR | ATR(14, Wilder) above its median over the last 100 bars | same |
| Tick velocity | tick volume above the average of the previous 20 bars | same |

- Every combination runs twice: all three filters on, and no filters.
- Defaults chosen because the trader's settings are unknown: EMA 200, ATR 14, a 100-bar median, a 20-bar average.

## Trade management
Simulated on the M1 BID and ASK path.

**Entry**
- A buy stop fills when the ASK high reaches the level, at the level or at the ASK open if price gaps through it.
- A sell stop is the mirror image.

**Stop and target**
- Stop 40 pips and target 400 pips from the fill.
- Longs exit on the BID, shorts on the ASK.

**Trailing stop**
- MT4 convention, with the trailing distance equal to the start value: 10 pips, or 6 pips as a second run.
- Once the trade is at least the start value in profit, the stop moves to the best price minus the distance, and only by steps of at least 1 pip.
- The first move therefore takes the stop to breakeven.

**Order of checks inside each M1 bar** (pessimistic)
1. A gap through the stop exits at the bar's open.
2. Otherwise the stop is checked.
3. Then the target.
4. Then the trailing stop is updated from the bar's best price. The new stop is used from the next bar.

- In the fill bar, only the stop is checked.
- Positions are not closed at 18:00. Only new orders stop then.

## Costs
- The real spread at every tick.
- Commission per round trip in price units:

  | Market | Commission |
  |---|---|
  | EURUSD, GBPUSD | 0.00007 |
  | USDJPY | 0.007 |
  | XAUUSD | 0.07 |
  | Indices | 0 |

- Financing: 0.008 % of price per night held (21:00 UTC rollover).

## Reported
- For each market × pip × timeframe × trail × filter set: trades, win %, profit factor, average R, net R, R per year,
  max drawdown in R, positive years out of 7, and how trades exit (stop, trail, target).
- R = loss at the 40-pip stop. At 1 % risk, 1 R = 1 % of the account.
- Pass mark: profit factor above 1.1 after costs, positive in at least 5 of 7 years, and holding up for both trail
  settings. One good cell in 192 does not count.
