# Classic opening range breakout on NQ: Dukascopy US100 bid/ask, 2013-05 .. 2026-10

Rules: `SPEC.md`, committed before the run. Code: `orb.py`. Results: `results/summary.csv` and `results/trades.csv.gz`.

| Opening range | Cost | 2013–2017 PF / R/yr | 2018–2021 PF / R/yr | 2022–2026 PF / R/yr | Win % |
|---|---|---|---|---|---|
| 5 min | real spread | 0.84 / −30.9 | 1.20 / +35.6 | 1.13 / +22.9 | 23–29 |
| 5 min | none | 1.03 / +5.6 | 1.27 / +47.0 | 1.15 / +26.2 | 26–30 |
| 15 min | real spread | 0.79 / −33.4 | 1.07 / +10.3 | 1.10 / +14.4 | 32–39 |
| 15 min | none | 1.03 / +3.9 | 1.15 / +21.3 | 1.13 / +18.3 | 36–40 |
| 30 min | real spread | 0.78 / −28.3 | 1.04 / +4.9 | 1.19 / +21.5 | 37–47 |
| 30 min | none | 0.96 / −4.5 | 1.08 / +9.3 | 1.21 / +23.0 | 41–47 |

**5-minute ORB, net R per year with the real spread:**

| 2013 | 2014 | 2015 | 2016 | 2017 | 2018 | 2019 | 2020 | 2021 | 2022 | 2023 | 2024 | 2025 | 2026 (Jan–Oct) |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| −53.3 | −30.0 | −26.3 | +2.0 | −34.5 | +88.1 | +37.2 | −18.3 | +35.6 | +59.4 | +5.7 | +31.8 | +27.0 | −13.4 |

## Findings
- **The original ORB is not dead on Nasdaq, but its edge depends on the market.**
  - Before costs it was flat in 2013–2017 (PF about 1.0).
  - It has been positive since 2018 (PF 1.08–1.27), when the index moved more inside each day.
- **Costs made the quiet years losing ones.** In 2013–2017 the opening ranges were small next to the spread, so every version lost money.
- **Even in the good regime it is lumpy.** The 5-minute version has a 23–29 % win rate, losing years (2020, 2026 so far) and long flat stretches.
