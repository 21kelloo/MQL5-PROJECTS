# Gold range breakout with a 1 % stop (SAPSAN range times) — FAIL

Rules in [SPEC.md](SPEC.md) (committed before running). Code: `g1.py` (engine: `../fx_range_breakout/fxrb.py`).
Dukascopy XAUUSD one-minute BID/ASK 2008-01 → 2026-10, spread + $7/lot. IS = 2008–2019, OOS = 2020 → 2026-10.

## Verdict: nothing qualifies in-sample, for both ranges

| Range | Best in-sample (1 % stop) | IS PF / net R | OOS PF / net R | Result |
|---|---|---|---|---|
| LON 08:00–11:00 | no TP | 1.04 / +30 | 1.04 / +18 | FAIL |
| ASIA 00:00–08:00 | TP 3R / none | 0.98 / −19 to −21 | 1.21 / +86 to +90 | FAIL |

All 14 rows (6 TP variants × 2 ranges + the opposite-edge reference) are in `results/all_variants.csv`.

- The Asian range with a 1 % stop looks good since 2020 (PF 1.18–1.21 for TP ≥ 1R, max drawdown 11 R) but lost
  in 2008–2019. By year (no TP, net R): 2008 +5.5, 2009 −20.3, 2010 −16.5, 2011 +5.2, 2012 −6.2, 2013 +14.6, 2014 +5.8,
  2015 −0.9, 2016 +3.1, 2017 +1.4, 2018 +4.0, 2019 −16.7, 2020 +12.9, 2021 +8.7, 2022 +4.9, 2023 +2.3, 2024 +15.5,
  2025 +15.2, 2026 +26.7. It works in the gold bull market since 2020, not before: the same pattern as `gold_session_breakout`.
- The 1 % stop is rarely reached (13.7 % of Asian trades, 12 % of London trades); most trades close at 18:00. So the
  trade is mostly "enter on the breakout and hold to the close", and the result follows gold's trend.
- Compared with the opposite-edge stop, the 1 % stop is better on both ranges since 2020 (Asia OOS PF 1.21 vs 1.09, drawdown 11 R vs 30 R).
