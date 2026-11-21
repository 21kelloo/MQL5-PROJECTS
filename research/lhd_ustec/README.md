# LHD daily breakout on USTEC (SPEC.md), Dukascopy USA100 M1 bid/ask 2013-06 .. 2026-11-13, results in R

| version | trades | win % | PF | net R | 2013-19 R | 2020-26 R | max DD R | pass |
|---|---|---|---|---|---|---|---|---|
| **SL 1000 / TP 3000 pts (10 / 30 index pts), as coded** | 1,237 | 18.0 | 0.63 | -388 | -64 | -324 | 394 | no |
| SL 1000 pts, daily refresh | 2,860 | 17.8 | 0.65 | -838 | -150 | -688 | 839 | no |
| SL 10000 pts (100 / 300 index pts), as coded | 667 | 27.7 | 1.14 | +70 | +10 | +59 | 37 | yes (weak) |
| SL 10000 pts, daily refresh | 2,860 | 26.4 | 1.06 | +138 | +123 | +14 | 124 | no |

- The user's setting (1000 points on Tickmill USTEC = 10 index points) loses every year since 2018: a 10-point
  stop on NAS100 is inside normal noise plus spread, so 13 % of trades win at 2020-26 prices (25 % needed at 1:3).
- "As coded" trades little: pendings are only removed on Friday 18:00-19:00 and Monday, and nothing new is placed
  while a pending rests, so stops often sit at old levels for days.
- 100 / 300 points as coded passes the rule only just (PF 1.14; 116 trades in 2013-19, 2025 -16 R); it was not the
  user's setting and is the best of 4 readings, so it is weak evidence.
By year: run_log.txt.

## Optimisation (SPEC_opt.md): 260 versions per symbol, chosen on in-sample only, tested once out-of-sample
| symbol | chosen in-sample | IS PF / R / DD | OOS 2020-26 PF / R / DD | result |
|---|---|---|---|---|
| USTEC (IS 2013-06..2019) | ATR(14) x0.75 stop, trailing only, daily refresh | 1.18 / +127 / 46 | 1.05 / +40 / 51 | FAIL |
| XAUUSD (IS 2008..2019) | 0.5 % stop, TP 2R + trailing, as coded | 1.38 / +167 / 11 | 0.98 / -6 / 31 | FAIL |

- USTEC: the 20 best in-sample versions were all positive out-of-sample (13 of 20 with PF >= 1.10), so wide
  ATR/% stops with trailing show a small trend edge (PF about 1.05-1.25), but the pre-registered pick missed 1.10.
  Chosen version by year: 2013 -7.8, 2014 +1.9, 2015 +47.4, 2016 -1.8, 2017 +59.5, 2018 +12.3, 2019 +15.5,
  2020 +7.5, 2021 +39.9, 2022 -1.7, 2023 -22.4, 2024 +33.1, 2025 -13.7, 2026 -3.1.
- XAUUSD: strong 2008-2018 (127 of 256 versions PF >= 1.10 in-sample), mostly gone since 2019. Chosen version by year:
  2008 +51.1 ... 2018 +11.0, 2019 -2.5, 2020 -20.9, 2021 -4.3, 2022 +1.6, 2023 +9.4, 2024 -12.1, 2025 +21.6, 2026 -1.2.
Full grids: opt/grid_US100.csv, opt/grid_XAUUSD.csv; logs opt_*.txt.

## Variants (SPEC_variants.md), chosen on in-sample only, tested once on 2020..end
| variant | USTEC chosen -> OOS | gold chosen -> OOS |
|---|---|---|
| A early entry (inside the range) | f 0.10, ATR x0.75, trailing, refresh -> PF 1.05, +32 R: FAIL | f 0.05, 0.5 %, trailing -> PF 1.00, +1 R: FAIL |
| **B EMA200 (D1) direction filter** | **0.5 % stop, TP 3R, as coded -> PF 1.24, +85 R, DD 22: PASS** | **0.5 x ATR stop, TP 3R + trailing, as coded -> PF 1.41, +85 R, DD 34: PASS** |
| C close beyond + momentum scalp | H1, body >= 1 ATR, candle stop, 1.5R -> IS PF 0.96, OOS 1.01: FAIL | H1, 1 ATR, ATR stop, 1.5R -> 0.94 / 0.90: FAIL |

B is robust in-grid: of the 20 best in-sample B versions, 20/20 profitable out-of-sample on both symbols (PF >= 1.10:
14/20 USTEC, 16/20 gold). Whole-period by year (R):
- USTEC B: 2014 +16.9, 2015 +7.1, 2016 +7.5, 2017 +30.9, 2018 +22.5, 2019 -2.7, 2020 +37.1, 2021 +30.1, 2022 0.0,
  2023 +3.0, 2024 +8.0, 2025 +7.7, 2026 -1.4. 836 trades, PF 1.28. Long-only days +157 R, short-only days +9 R.
  Same settings without the filter: PF 1.19, +136 R.
- Gold B: 2008..2019 all positive except 2012 (-2.3); 2020 +16.8, 2021 -18.5, 2022 -8.7, 2023 +13.3, 2024 +18.8,
  2025 +46.0, 2026 +17.4. 1,143 trades, PF 1.43. Long-only days +196 R, short-only days +34 R.
  Same settings without the filter: PF 1.19, +133 R.
Caveat: both markets trended up for most of the test; the filter mostly keeps longs in an uptrend.
Variant C loses in every version on both symbols (24/24 negative in-sample).
