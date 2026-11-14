# Live (Vantage demo, SAPSAN 1.10) vs Dukascopy bid/ask backtest, trade by trade

- `live_vs_bt.py` matches each live SAPSAN trade (comment `XX_v4 r=...`) to a backtest trade of the same strategy and
  direction opened within 90 minutes. Live R = profit / the risk money in the comment.
- Backtest: the same SAPSAN rules (`research/sapsan_bidask/code`). Oct 20–30 uses the existing 2020–2026 run.
  Nov 9–13 uses a rebuilt window: repo CSVs (2025-03 .. 2026-10-30) plus Dukascopy M1 for 2026-11-01..13
  (`build_window.py`, `run_window.py`). The window run reproduces the old run exactly for Jun–Oct 2026
  (921 of 921 trades identical).

| | Oct 20–30 | Nov 9–13 |
|---|---|---|
| Files | `oct20_30.csv` | `nov09_13.csv` |
| VB, NM, GS, AC, IBS, RG | match | match |
| NO | 3 of 3 | 2 of 3 |
| RB | 4 of 6 | 3 of 5 |
| SD | 3 of 3 | 2 of 3 |
| DC | 0 of 2 | 1 of 2 |
| RJ (USDJPY) | 4 of 8 | 2 of 6 |

Nov 9–13, weighted by EA risk: live +4.5 R, backtest −2.2 R. Most of the gap is RJ: live +6.3 R vs backtest −0.3 R.
Range6J USDJPY fills at different times and levels from the tested settings, so the live range differs; the cause
needs the live set file.
