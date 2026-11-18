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
