# LH (V4.0, nine presets, MINE+CAP) on CME Micro Gold MGC, 2020-2026 (SPEC.md)

Data: Databento GLBX.MDP3 MGC.v.0 ohlcv-1m + bbo-1m (bought, USD 14.58 total incl. re-fetch and roll windows).
34 rolls, ratio back-adjusted at same-minute prices (1 fallback). Median spread 2 ticks.

Run 1 (PF 0.55, FAIL) is INVALID: broken bbo quotes (SPEC amendment 4, found by diag/). Files: results/run1_invalid_*.

Run 2 (fixed bars) result: **PASS at USD 2 RT** (narrow). 13,172 trades, win 84.6 %, PF 1.13, net +16.2 R,
2020-22 +4.3 R, 2023-26 +11.8 R, max DD 6.5 R, every year and all 9 presets positive.
USD 1: PF 1.16 +20.6 R. USD 3: PF 1.09 +11.8 R (would fail). Before commission PF 1.20, +25.0 R.
Reference, same engine on Dukascopy gold CFD 2020-26: PF 1.37, +44 R. MGC is clearly weaker and cost-sensitive.
Next per SPEC: 2013-2019 check.

## 2013-2019 check on GC (full-size gold futures, SPEC "2013-2019 check")
Data: Databento GC.v.0 ohlcv-1m + bbo-1m 2013-19 (USD 12.10) + missing 2015-05..12 bbo (first file stopped at 2015-05-01,
USD 0.32) + GC.v.1 roll windows (USD 0.44). 35 rolls, all at same-minute prices (0 fallback), ratios 0.9998-1.0082.
About 1,100 bars a day every year. Spread median 1 tick, 99 % 0.33, 99.9 % 4.56, max 13.5 (inside the 0.5 % quote check,
kept as pre-registered). Same engine, constants, presets, cost rule. Stats on trades closed 2013-07-01 .. 2019-12-31.

Result: **PASS**. At USD 2 RT: 13,676 trades, win 85.4 %, PF 1.34, net +40.4 R, 2013-16 +32.3 R, 2017-19 +8.1 R, max DD 6.9 R.
USD 1: PF 1.41 +48.0 R. USD 3: PF 1.27 +32.7 R. Before commission PF 1.48 +55.6 R.
By year (USD 2): 2013 H2 -2.1, 2014 +8.9, 2015 +8.5, 2016 +17.0, 2017 +3.5, 2018 -0.5, 2019 +5.0. All 9 presets positive.
Win % falls to 59.6 at USD 3 because many moved-stop exits lock only about USD 0.30-0.40/oz at 2013-19 prices; at 0.30
commission they flip to small losses (PF barely moves). Files: results_gc/ (trades file kept local), results_gc_summary.txt.
Total Databento spend: USD 27.44.
