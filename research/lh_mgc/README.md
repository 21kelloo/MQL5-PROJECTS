# LH (V4.0, nine presets, MINE+CAP) on CME Micro Gold MGC, 2020-2026 (SPEC.md)

Data: Databento GLBX.MDP3 MGC.v.0 ohlcv-1m + bbo-1m (bought, USD 14.58 total incl. re-fetch and roll windows).
34 rolls, ratio back-adjusted at same-minute prices (1 fallback). Median spread 2 ticks.

Result: **FAIL**. 13,460 trades, win 82 %, PF 0.55, net -115.9 R at USD 2 RT (-111 R at USD 1, -120 R at USD 3).
Negative every year 2020-2026 and in all 9 presets. Before commission PF 0.58 (-106.7 R).

Reference (same engine, Dukascopy gold CFD 2020-26, spread + 0.07 comm + swap): PF 1.37, +44 R, every year positive.
The gap is too large to be costs. Not yet explained; possible causes: thin-print wicks in futures trade bars making
fake swings/fills, and bid/ask bars built as trade bar +- half spread (pessimistic on bar extremes). Not investigated.
2013-2019 not bought (rule: only after a pass).
