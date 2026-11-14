# PortfolioEA NAS strategies on Dukascopy US100 bid/ask (2013-05 .. 2026-11)

- **Rules:** `SPEC.md`, committed before any run (commit `71bb760`). **Code:** `nas_pea.py`, `summarize.py`, `vs_sapsan.py`.
- **Results:** `results/` (all trades, summary, R by year, equity curves, comparison with SAPSAN).

## Port check
Over 2025-01 .. 2026-08, the window of the original Python out-of-sample test on NQ futures, the trade counts match
that test closely. This confirms the logic port; only the prices (US100 CFD vs NQ futures) and the costs differ.

| | Python on NQ: trades / win % / PF | This test on US100: trades / win % / PF |
|---|---|---|
| Trial 39 | 1,236 / 49.2 / 1.16 | 1,214 / 45.6 / 1.00 |
| Trial 16 | 774 / 61.1 / 1.19 | 782 / 60.2 / 1.14 |
| Trial 6 | 1,354 / 59.1 / 1.15 | 1,342 / 56.6 / 1.06 |

## Results (R = stop distance)
| Strategy | 2013-05..2019: PF / net R | 2020..2026-11: PF / net R | Pass |
|---|---|---|---|
| ORB Trial 16 | 0.87 / −39.7 | 1.07 / +82.5 | no |
| ORB Trial 39 | 0.87 / −78.0 | 1.02 / +47.6 | no |
| ORB Trial 6 | 0.89 / −69.3 | 1.01 / +20.4 | no |
| VWAP Pullback | 0.96 / −13.4 | 1.07 / +108.3 | no |

- **None passes** (PF ≥ 1.10 and positive in both periods). All four lose every year (or almost every year) from
  2013 to 2019, and have a thin edge since 2020.
- **Effect on SAPSAN 1.20 + LH 2.5X** (`results/vs_sapsan.txt`): correlation is low, 0.11–0.13.
  - VWAP or Trial 16 adds R per year but raises the drawdown and the number of −5R days.
  - Trial 39 and Trial 6 make the portfolio worse.
