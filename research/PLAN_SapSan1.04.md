# Plan: SapSan 1.04 (IBS only), written 2026-12-10

**Waiting on:** the Dukascopy XAUUSD ticks for 2020–2024 (log: `D:\duka_cache\tick_download_2020_24.log`). When they arrive:
1. Run the frozen v7 LH design (M30/25/max2/RV≥0.9, fixed $100) on Dukascopy ticks: IS 2020–23, OOS 2024–26. Include the equity curve.
2. Run SAPSAN LH, all 9 presets, on the same ticks.
3. Decide whether to keep or remove LH.

**SapSan 1.04: change IBS only** (from `research/reel_cards_tt_ibs_ac`, Addendum A)
- `InpIB_Dir` → long only (shorts lose: −34R on US100 and −57R on US500 without the filter, about 0 with it).
- `InpIB_UseMA` → false (the 200-day filter skips the best dips).
- `InpIB_StopATR` 2.0 → 4.0 (crash stop only; worst trade about −5R).
- Keep the exit: IBS ≥ 0.70, previous high, max 5 days.

Expected result 2016–2026, long only, your exit, no filter, 4×ATR stop:
- US100: +76R, DD 5.5R.
- US500: +42R, DD 7.2R.

Your live US500 set today: +30R, DD 11.6R.

**Caveat:** this is the best of 48 settings on the full sample (no untouched period).

**Unchanged in 1.04:** everything else. Turnaround Tuesday is not added. 1.03 stays as it is.
