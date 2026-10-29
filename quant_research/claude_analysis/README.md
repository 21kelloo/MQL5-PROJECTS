# Backtest analysis scripts

Python scripts and small JSON results from analysing MT5 / NinjaTrader backtests (large HTML reports and pickles are not included – re-run the `parse.py` / `build_data.py` scripts on the original reports to rebuild them).

* `multirange_timeframes/` – MultiRange breakout on NQ across 1m–4h and RR 0.5 / 1: per-timeframe stats, cost stress test, significance tests, 210-combination search with in-sample/out-of-sample check, and Lucid prop-pass Monte Carlo. Run `python stats1.py`, then `combos.py`, then `final.py`.
  Result: best set = 3m 1RR + 15m 0.5RR + 1h 0.5RR.
* `bt*`, `v420`–`v440`, `plan` – nas & gold portfolio EA versions, FTMO / GFT pass simulations.
* `ibs`, `ibs1`, `qs`, `r6j`, `trio`, `nm` – individual strategy candidate analyses.
