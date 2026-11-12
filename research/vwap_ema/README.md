# VWAP + EMA break-and-retest strategy: Dukascopy bid/ask, 2020-01 .. 2026-10

Rules: `SPEC.md`, committed before any result (commit `086143a`) and not changed afterwards. Code: `vwap_ema.py`.
Results:
- `results/summary.csv`: 28 runs, with net R per year.
- `results/trades.csv.gz`: every trade.
- `results/log.txt`: the run log.

Setup: H1 EMA 8/20 day bias; M5 VWAP (reset at 00:00 server time) break, retest and 9/8 EMA cross within 3 candles;
exit on an M5 close beyond the 8 EMA. Two protective stops are tested: (A) the retest candle's low/high, at least 0.5 × ATR;
(B) 1.5 × ATR. The cost is the real spread plus commission and financing. 1 R = the initial stop.

## Verdict: loses everywhere
All 28 runs lose: 7 markets × 2 stops × 2 cross EMAs. Profit factor 0.35–0.62. Only one market-year in all 28 runs is positive:
US100 with stop A and the 9 EMA, in 2026.

| Market | PF, 9 EMA (stop A / B) | R per year, 9 EMA (A / B) | Win % |
|---|---|---|---|
| XAUUSD | 0.39 / 0.44 | −78.7 / −53.4 | 16–18 |
| EURUSD | 0.43 / 0.43 | −107.9 / −74.3 | 17–18 |
| GBPUSD | 0.39 / 0.36 | −96.7 / −80.9 | 15–16 |
| USDJPY | 0.46 / 0.47 | −80.9 / −56.7 | 18–20 |
| US100 | 0.61 / 0.58 | −40.7 / −30.8 | 20–21 |
| GER40 | 0.55 / 0.48 | −55.1 / −50.4 | 20–21 |
| US500 | 0.55 / 0.58 | −48.4 / −29.5 | 21–24 |

The 8 EMA gives the same picture (PF 0.35–0.62).

## Why
- The entry needs the EMA to be crossing VWAP at the retest. At that moment price, VWAP and the EMA are all at nearly
  the same level, so the next M5 close lands on the wrong side of the 8 EMA about as often as not.
- The median trade lasts 10 minutes, about two candles.
- Each of those short trades pays the spread, so the strategy is many small losses with rare larger wins.
- Average win is 1.3–2.0 R and average loss 0.7–0.9 R, with a win rate of only 15–24 %.

## Limits
The break, retest and cross definitions are this test's precise reading of the description (SPEC.md). A looser
retest or a later exit would be a different strategy and would need its own test with rules fixed beforehand.
