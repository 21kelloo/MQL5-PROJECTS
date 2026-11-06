# Flash ORB – 9:30 NY candle breakout (fixed "Flash Trigger ORB")

EA: `EAs_2026/FlashORB.mq5`. Simulator: `flash_sim.py`.

Two bugs in the original RQ code were fixed:
1. The candle time was a fixed UTC time, so it ignored daylight saving. 14:30 UTC is the 9:30 NY open only in winter.
2. The 23:59 UTC close never fired on M15 bars, so trades were held overnight until SL or TP.

## NAS100 results, 2021–2025 (M1 data, spread included)
| Version | Trades | Win % | Avg R | Total R | Max DD R |
|---|---|---|---|---|---|
| Original (14:30 UTC, no end-of-day close) | 886 | 26.6 | +0.05 | +44 | 29 |
| Fixed: 9:30 NY, flat 16:00 NY, RR3 | 1273 | 48.6 | +0.08 | +99 | 15 |
| Fixed, RR1 | 1128 | 54.3 | +0.08 | +85 | 15 |

With the fixes, every year was positive (+13R to +26R).

On 2013–2020 (Dukascopy M15) the fixed version lost: −61R on NAS100 and −90R on US500. The edge appeared only after 2020.

On days both strategies trade, results correlate +0.73 with NightORB and +0.42 with VaultBreak. Gold loses with every setting.
