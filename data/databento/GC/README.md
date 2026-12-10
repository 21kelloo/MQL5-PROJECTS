# GC (CME gold futures) 1-minute data, 2020-01-01 to 2026-12-09

Source: Databento GLBX.MDP3, bought 2026-12-10 for $19.43. Downloaded by `../fetch_gc.py`.

- `GC.v.0_*` is the front contract (continuous, volume-based roll) and `GC.v.1_*` is the next contract (used to price the rolls).
- `ohlcv-1m` holds trade bars; `bbo-1m` holds the best bid/ask sampled every minute.
- There is one `.dbn.zst` file per year. Read them with `databento.DBNStore.from_file(path).to_df()`.
- No API key is stored here. Set `DATABENTO_API_KEY` in the environment when you re-run the fetch.
