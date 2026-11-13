# ATR candle (SAPSAN "AC", XAUUSD) with swing-trailing exits: rules fixed before running

Question: does gold's ATR-candle breakout improve with the exits chosen for CE50 (15-minute swing trail, breakeven at
+1 R, 5 R target)? Everything below is written before any result and is not changed afterwards.

## Data
- Dukascopy XAUUSD one-minute BID and ASK, 2008-01 .. 2026-10. The first ATR(200) bars are warm-up.
- Server time = New York + 7 h.

## Entry (unchanged from SAPSAN AC)
- **Signal:** an H1 candle whose range is greater than 2.5 × ATR(200) (MT5 iATR, the mean true range), closing in its top 25 % (buy) or bottom 25 % (sell).
- **Fill:** market at the next bar open (longs at the ASK, shorts at the BID).
- **At most 3 AC trades open at once.**
- **Stop:** 0.5 % of the signal candle's close. 1 R = entry to stop.

## Exit sets (stops on the BID for longs and the ASK for shorts, every M1 bar; pessimistic order: gap, stop, then target)
| Name | Exits |
|---|---|
| CURRENT | 0.5 % stop, 3.5 % target (about 7 R). No trailing, no time limit. |
| SWING | CURRENT plus the stop trailed to each M15 BID swing (1 bar each side) confirmed after entry. Only ever tightens. Works across days. |
| SWING+BE | SWING plus the stop to entry once the trade has been +1 R in favour (from the next M1 bar). |
| SWING+BE+5R | SWING+BE with the target at 5 R instead of 3.5 %. This is the set chosen for CE50, without its 16:00 New York exit, because AC is a multi-day strategy. |

## Costs
The real spread at every tick, 0.07 commission per round trip, and 0.008 % of price per night held (as SAPSAN).

## Check and pass mark
- **Check:** CURRENT must reproduce the SAPSAN AC long-history run (`results/m1l_XAUUSD.pkl`, strategy AC).
- **Periods:** 2008–2019 and 2020–2026-10.
- **Pass mark:** a new exit set counts as an improvement only if it beats CURRENT on both profit factor and net R in both periods.
- It is also reported inside the BrightFunded portfolio (AC weight 0.5).
