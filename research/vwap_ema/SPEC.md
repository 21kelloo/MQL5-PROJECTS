# VWAP + EMA break-and-retest trend strategy: rules fixed before running

The trader's description: take the day bias from EMA 8/20 on H1 and trade only in that direction. On M5, wait for
price to break VWAP and retest it while the 9 (or 8) EMA crosses VWAP; enter there; hold until an M5 candle closes
beyond the 8 EMA. The trader's answers to the open questions:
- test both stop types;
- VWAP resets at 00:00 server time;
- the EMA/VWAP cross may come up to 3 candles before the retest;
- all seven markets.

Everything below is written before any result and is not changed afterwards.

## Data and clock
- Dukascopy one-minute BID and ASK, 2020-01-01 .. 2026-10-30.
- Markets: XAUUSD, EURUSD, GBPUSD, USDJPY, US100, GER40, US500.
- Server time = New York + 7 h (Vantage-style; it follows US daylight saving).
- Charts and indicators use BID prices, as MT5 charts do.
- M5 and H1 bars are built from M1 in server time.

## Indicators
- VWAP: on M5 bars, typical price (H+L+C)/3 weighted by tick volume, cumulative from 00:00 server time, reset each day.
- EMA 8 and EMA 9 on M5 close.
- Bias: EMA 8 and EMA 20 on H1 close, using the last completed H1 bar.
  - Bullish if EMA 8 is above EMA 20: buys only.
  - Bearish if EMA 8 is below EMA 20: sells only.
- ATR(14, Wilder) on M5.

## Entry (buy; sells are the mirror image)
1. **Break:** an M5 candle closes above VWAP, and the candle before closed at or below VWAP.
2. **Retest:** within the next 12 candles (1 hour), the first candle whose low touches or goes below VWAP and that
   closes above VWAP.
   - If any candle closes back below VWAP before that, the break is cancelled.
   - Only the first retest of a break counts.
3. **Cross:** the cross EMA crosses above VWAP on the retest candle or in the 3 candles before it.
   The cross EMA is 9 in the main test and 8 in a second test.
4. **Bias:** the bias is bullish at the close of the retest candle.
5. **Fill:** buy at the ASK open of the next candle.

Signals that come while a position is open are ignored. One position at a time.

## Exit
- **Rule exit:** an M5 candle closes below EMA 8 (BID close). The trade exits at the next candle's open: BID for longs, ASK for shorts.
- **Protective stop**, tested as two variants:
  - A: the retest candle's low for buys (BID) or its high for sells (ASK). The stop must be at least 0.5 × ATR from
    entry; if it is closer, it is widened to 0.5 × ATR. This guard is added because a stop inside the spread
    cannot be traded or sized.
  - B: 1.5 × ATR(14) from entry.
- The stop is checked on every M1 bar: longs on the BID low, shorts on the ASK high. A gap through it exits at the open.
- No time filter and no take-profit, as described. Positions can stay open overnight.

## Costs
- The real spread at every tick.
- Commission per round trip in price units:

  | Market | Commission |
  |---|---|
  | EURUSD, GBPUSD | 0.00007 |
  | USDJPY | 0.007 |
  | XAUUSD | 0.07 |
  | Indices | 0 |

- Financing: 0.008 % of price per night held (rollover at 00:00 server time).

## Grid and pass mark
- The grid: 7 markets × 2 stops (A, B) × 2 cross EMAs (9, 8) = 28 runs.
- R = the initial stop distance, so at 1 % risk, 1 R = 1 % of the account.
- Reported per run: trades, win %, profit factor, average R, net R, R per year, max drawdown in R, positive years out
  of 7, median hold time, and the share of exits by rule versus by stop.
- Pass mark per market: profit factor above 1.1 and at least 5 of 7 years positive, for both stop variants with the 9 EMA.
