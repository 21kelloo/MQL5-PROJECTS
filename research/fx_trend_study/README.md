# Trend-strategy study: AUDUSD, NZDUSD + XAUUSD, GBPJPY, US100, US30, GER40 (H4, D1)

Report: Claude Docs "Trend strategy research: AUDUSD, NZDUSD and five momentum markets".
Spec fixed before testing: `SPEC.md` (commit 9ae0ce6).

## Reproduce
1. Data (H1 CSV, GMT, single price; provenance unverified):
   ```
   git clone --filter=blob:none --no-checkout https://github.com/TheSnowGuru/Stocks-Futures-Financial-Time-series-Tick-Bar-Data sg
   cd sg && git checkout 5fa48d39 -- forex/audusd/AUDUSD_H1.csv forex/nzdusd/NZDUSD_H1.csv forex/gbpjpy/GBPJPY_H1.csv \
       commodities/gold/XAUUSD_H1.csv indices/nasdaq100/USATECHIDXUSD_H1.csv indices/dow30/USA30IDXUSD_H1.csv indices/dax30/DEUIDXEUR_H1.csv
   ```
   Set `SG` in `code/data_audit.py` to that folder and `OUT` / `DATA` (also in `code/engine.py`) to a data folder.
2. `python3 code/data_audit.py` -> data quality report (`results/data_audit.json`) + H1/H4/D1 pickles (NY-close clock).
3. `python3 code/run_baseline.py` -> `results/baseline_metrics.csv` + trade lists `results/trades/<SYM>_<TF>_<STRAT>.csv`.
4. `python3 code/run_grid.py` -> `results/grid_metrics.csv` (9 parameter sets per strategy, every market/TF/period)
   and `results/walkforward_trades.csv` (4-year fit, 1-year test).
Python 3.11, pandas, numpy. Runtime about 1 minute on 2 cores.

## Files
- `code/engine.py` indicators, H1-path execution, costs/swap, metrics, period splits.
- `results/gross_vs_net.csv`, `market_character.csv`, `grid_robustness.csv`, `walkforward_summary.csv` derived tables.
- Trade CSV columns: entry_t, exit_t (NY+7 clock), dir, entry, exit, R (net), costR, mfeR, maeR, why (stop/rule/end), nights.
