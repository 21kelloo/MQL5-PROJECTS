# Parabolic SAR flip stop-order strategy: Dukascopy bid/ask, 2020-01 .. 2026-10

Rules: `SPEC.md`, committed before any result (commit `b0b86d9`) and not changed afterwards. Code: `psar_flip.py`
(numba). Results:
- `results/summary_all.csv`: all 192 runs, with net R per year and how trades exit.
- `results/trades_*.csv.gz`: every trade.
- `results/log_part*.txt`: run logs.

The grid: 8 market/pip sets × 6 timeframes (M1 .. H4) × 2 trailing settings (10 and 6 pips) × 2 filter sets
(none / trend + ATR + tick velocity). Entries only from 04:00 to 18:00 GMT. Stop 40 pips, target 400 pips.
The cost is the real spread at every tick plus commission and financing. 1 R = the 40-pip stop = 1 % of the account at 1 % risk.

## Verdict: not a usable edge
- 22 of the 192 runs have a profit factor above 1, and 12 above 1.1.
- Only one market/timeframe/filter setting meets the pass mark set in advance (PF above 1.1 and at least 5 of 7 years positive, for both trail settings):
  **US500 H4 with filters**. That is 69 trades in almost 7 years, PF 1.32–1.47, about **+0.5 % a year** at 1 % risk.
  With 96 settings tried, one marginal pass is what chance alone would produce, and it is too small to trade.
- Gold with a $0.10 pip loses on every timeframe: PF 0.29–0.61, with at most 1 of 7 years positive.
- Gold with a $0.01 pip is impossible: the 40-pip stop ($0.40) is the size of the spread, so about 99 % of trades stop out.

| Market | PF range over 24 runs | Runs with PF > 1 |
|---|---|---|
| EURUSD | 0.78–1.18 | 2 |
| GBPUSD | 0.70–1.09 | 2 |
| USDJPY | 0.78–1.10 | 4 |
| XAUUSD ($0.10 pip) | 0.29–0.61 | 0 |
| US100 | 0.76–1.52 | 5 |
| GER40 | 0.73–1.22 | 4 |
| US500 | 0.81–1.47 | 5 |

## Why it loses: the trailing stop
- The 400-pip target was reached in **38 of 1.25 million** simulated trades.
- A 6–10-pip trail on a 40-pip stop closes every winner almost straight away.
- Average win is about 0.21–0.29 R and average loss about 0.63–0.75 R.
- Losses are often less than a full R because some trades stop out after the trail has moved the stop to breakeven or into small profit.

| Market | Win % | Avg win R | Avg loss R | Win % needed to break even |
|---|---|---|---|---|
| EURUSD | 72.3 | 0.208 | −0.630 | 75.2 |
| GBPUSD | 71.6 | 0.209 | −0.659 | 75.9 |
| USDJPY | 71.4 | 0.216 | −0.638 | 74.7 |
| XAUUSD | 58.4 | 0.291 | −0.745 | 71.9 |
| US100 | 66.2 | 0.286 | −0.682 | 70.5 |
| GER40 | 68.6 | 0.277 | −0.676 | 70.9 |
| US500 | 72.3 | 0.228 | −0.650 | 74.0 |

The strategy wins 58–72 % of trades. That looks good on a chart, but in every market it is 1.7–13.5 points short of break-even.
The filters cut the number of trades but do not fix this.

## Limits
- The trader's real filter settings and PSAR parameters are unknown. Standard ones were used (SPEC.md), so a
  different definition could behave differently. The basic arithmetic of a tight trail against a 40-pip stop does not depend on them.
- The simulation runs on M1 bars, not ticks. With a 6–10-pip trail, how price moves inside a minute matters.
  The order of checks is pessimistic for the stop, and the trail is updated from each bar's best price.
- The trailing distance follows the usual MT4 convention: the distance equals the start value, so the first move takes the stop to breakeven.
