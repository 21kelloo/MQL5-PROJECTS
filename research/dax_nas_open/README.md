# GER40 opening direction -> NAS100: results (rules in SPEC.md, unchanged)

Dukascopy M1 BID+ASK, GER40 + US100, Oct 2013 .. Oct 2026, 3,327 days, real Frankfurt / New York clocks.

## Facts
| GER40 window (Frankfurt) | Period | Same direction, same time | NAS next window follows GER40 | NAS next window up (baseline) |
|---|---|---|---|---|
| 09:00-09:30 | 2013-19 | 79.5 % | 47.0 % | 49.6 % |
| 09:00-09:30 | 2020-26 | 75.4 % | 46.0 % | 52.8 % |
| 09:00-10:00 | 2013-19 | 77.5 % | 51.4 % | 52.2 % |
| 09:00-10:00 | 2020-26 | 74.5 % | 51.3 % | 49.5 % |

- The observation is true: NAS moves the same way as GER40 during the same 30/60 minutes about 75-80 % of the time.
- But it is simultaneous. After GER40's move is known, NAS's next move follows it only 46-51 % of the time (a coin flip).

## Trades (all 6 variants fail in both periods)
See `results/trades_summary.csv`. Every variant has PF 0.43-0.97 and a negative average. Variant A trades NAS in its
pre-market (03:30-05:00 New York), where the spread alone (~0.03 % per trade) costs more than any move it catches;
always-long loses the same amount. Variant B (NY 09:30 entry) is close to zero gross and still negative.

# v2: the user's idea as clarified (SPEC_v2.md): GER40 opening-range break -> NAS100 at 09:25 New York
`results/v2_summary.csv`. All 6 variants fail. PF 0.79-1.05, NAS follows the GER40 break direction 49-52 % of the time.
Days with no break by 09:25 NY are rare (0.2-4 %), so the "skip" filter almost never applies.
Best: range 09:00-09:30, exit 60m: 2013-19 PF 0.89 (-28.5 %), 2020-26 PF 1.05 (+20.4 %, t 0.80, mostly 2022 + 2025).

# v3: GER40 first 15/30-min candle colour -> NAS100 09:29 NY (SPEC_v3.md)
`results/v3_summary.csv`. All 4 fail, in every period: PF 0.75-0.94, win 45-48 %.

# Longs / shorts split (post-hoc, asked by the user after seeing results)
`by_direction.py`, `results/by_direction.csv`. 18 variants x 2 sides: none passes. Best single cell PF 1.09 (v2 30m range, 60m exit, longs 2020-26) with PF 0.91 in 2013-19.

# v4: GER40 last-X-candle breakout -> NAS100 09:29 NY (SPEC_v4.md)
`results/v4_summary.csv`. 6 versions x all/long/short: none passes. All trades PF 0.73-0.95; longs best at PF 1.04 (2020-26) but below always-long.
