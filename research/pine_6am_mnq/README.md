# 6AM+ Pending Breakout (Pine v6, default inputs) on CME MNQ 2019-05 .. 2026-11-18, 1m .. 4H (SPEC.md)

Data: Databento MNQ.v.0 ohlcv-1m (USD 9.71) + MNQ.v.1 roll windows (USD 0.34). 30 rolls, additive back-adjusted at
same-minute prices (0 fallbacks). Engine `pine6am.py` replays the Pine script with TradingView broker-emulator rules
(hand-checked cases in `test_engine.py`). Costed = USD 2 RT + 1 tick on every stop fill.

| TF | PF raw | PF costed | net costed USD | 2019-22 | 2023-26 | max DD | PASS |
|---|---|---|---|---|---|---|---|
| 1m | 0.96 | 0.65 | -5,900 | -2,709 | -3,191 | 6,144 | no |
| 2m | 1.00 | 0.74 | -5,373 | -2,584 | -2,790 | 5,560 | no |
| 3m | 0.96 | 0.75 | -6,262 | -3,208 | -3,053 | 6,474 | no |
| 5m | 0.97 | 0.80 | -6,116 | -3,510 | -2,606 | 6,597 | no |
| 10m | 0.93 | 0.80 | -8,156 | -2,918 | -5,238 | 8,531 | no |
| 15m | 0.99 | 0.88 | -5,682 | -2,922 | -2,760 | 7,086 | no |
| 30m | 1.03 | 0.94 | -3,747 | -414 | -3,332 | 4,641 | no |
| 45m | 1.06 | 0.98 | -1,385 | -756 | -630 | 4,078 | no |
| 1H | 1.12 | 1.05 | +4,177 | +2,386 | +1,792 | 4,353 | no (PF < 1.10) |
| 2H | 1.06 | 1.02 | +2,271 | +2,251 | +20 | 5,819 | no |
| 3H | 0.97 | 0.94 | -10,054 | -4,470 | -5,584 | 18,790 | no |
| 4H | 1.18 | 1.16 | +35,218 | +15,357 | +19,860 | 6,501 | **yes** (1-min path: PF 1.14, +32,752) |

TradingView-default path shown; 1-minute-path results are in summary.txt (same picture; 2H improves to PF 1.06).
1 contract, ~1,940 trades per TF (one a day). By year: by_year_costed.csv.

4H notes:
- 4H bar 06:00-10:00 New York includes the 09:30 cash open; 3H (06-09) and 2H (06-08) do not. The neighbouring 3H
  fails clearly, so per SPEC the 4H pass may be luck; it needs an out-of-sample test before any money.
- 4H positions are held a median 8 h and 45 % stay open past New York midnight. In 529 of 1,826 trades the next day's
  re-arm (`strategy.exit` with the same id) moved the open trade's SL/TP to the new day's range: those trades made
  +18,306 USD, the other 1,297 trades +16,912 USD. A port that does not copy this Pine behaviour is a different strategy.
- Bar alignment assumed: CME bars start 18:00 New York (TradingView standard for CME); 4H bars 18/22/02/06/10/14.
