# Noise band with fixed stop / RR — US100, GER40, gold (SPEC.md, pre-registered 2026-12-03)

Dukascopy M1 bid/ask, 2014-01 → 2026-10-30. 6 stops × 7 RR (0.5–4) per market, one trade a day, chosen on 2014–2019
only (plateau rule), judged on 2020–2026. `nb.py` runs everything; `results/grid.csv` has all 126 variants, `output.txt` the log.

## Result: all three markets FAIL — nothing was eligible in-sample

| Market | Best in-sample PF (2014–19) of any variant | Variants with IS PF ≥ 1.10 | Out-of-sample 2020–26 |
|---|---|---|---|
| US100 | 1.095 (0.5 % stop, RR 3) | 0 of 42 | most variants PF 1.15–1.32 |
| GER40 | 1.099 (band/VWAP stop, RR 4) | 0 of 42 | most variants PF 1.03–1.18 |
| XAUUSD (all day from 18:00 NY) | 0.84 | 0 of 42 | every variant PF < 1 (0.34–0.95) |

- **Gold:** loses with every stop and every RR in both periods. With the day starting at 18:00 NY, most first breakouts come
  in the thin Asian hours (18:00–22:00 NY), where the 14-day average move is small, so the band is broken by noise.
  2024–2026 was slightly positive, 2014–2023 negative every year.
- **US100:** flat 2014–2019 except 2018 (+48.6 R for the best-looking variant), clearly positive 2020–2024, negative 2025.
  The edge exists only after 2020, so it cannot be told apart from a regime that may not last.
- **GER40:** small, alternating years; no variant clears PF 1.10 before 2020.
- Checks: 9 Apr 2025 US100 enters long at 10:00 as in the hold version; trade counts and exit reasons are as expected.
Nothing goes to the portfolio test. Recorded as tested and rejected.
