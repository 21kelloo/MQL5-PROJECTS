# LH (V4.0, nine presets, MINE+CAP) on CME Micro Gold MGC, 2020-2026 (SPEC.md)

Data: Databento GLBX.MDP3 MGC.v.0 ohlcv-1m + bbo-1m (bought, USD 14.58 total incl. re-fetch and roll windows).
34 rolls, ratio back-adjusted at same-minute prices (1 fallback). Median spread 2 ticks.

Run 1 (PF 0.55, FAIL) is INVALID: broken bbo quotes (SPEC amendment 4, found by diag/). Files: results/run1_invalid_*.

Run 2 (fixed bars) result: **PASS at USD 2 RT** (narrow). 13,172 trades, win 84.6 %, PF 1.13, net +16.2 R,
2020-22 +4.3 R, 2023-26 +11.8 R, max DD 6.5 R, every year and all 9 presets positive.
USD 1: PF 1.16 +20.6 R. USD 3: PF 1.09 +11.8 R (would fail). Before commission PF 1.20, +25.0 R.
Reference, same engine on Dukascopy gold CFD 2020-26: PF 1.37, +44 R. MGC is clearly weaker and cost-sensitive.
Next per SPEC: 2013-2019 check.
