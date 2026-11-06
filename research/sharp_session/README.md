# Sharp Session – Harry Sharp "Story / Zone / Strat" breakout, mechanised

Source: Harry Sharp interview (IQ Capital, YouTube Rk2G9E7axXw). EA: `EAs_2026/SharpSession.mq5`. Simulator: `harry_sim.py`.

## Rules used (long; short is the mirror)
1. Bias: previous D1 candle bullish AND the H4 candle that closed before the session bullish (mixed = no trade).
2. Window: NY open hour, 9:30–10:30 NY (16:30–17:30 server NY+7). Hard exit 12:00 NY (19:00 server).
3. Range = 6 bars before the breakout bar, at least 2 bearish; range level = highest body.
4. Breakout bar: bullish, first close above the range level, size <= 50% of range height, body >= 50% of its size.
5. Trigger: a later bar must first dip >= 0.2 x ATR(14) below its own open (bottom wick), then break the breakout high (buy stop).
   A bar closing back at/below the range level cancels the setup.
6. SL = breakout bar low. TP = 1R (variant: BE at 1R, TP 2R). One trade per session.

## Results (M1 data, spread included, R units)
| Market / TF / session | Trades | Win % | Avg R | Total R | Max DD R |
|---|---|---|---|---|---|
| NAS100 M5 NY, TP 1R | 135 (2021–2025) | 59.3 | +0.16 | +22.0 | 7.0 |
| NAS100 M5 NY, BE + TP 2R | 135 | 36.3 | +0.21 | +28.8 | 8.8 |
| US500, XAUUSD, London session, M15 | – | – | about 0 or negative | – | – |

By year (TP 1R): 2021 +14.5R, 2022 −0.6R, 2023 −3.8R, 2024 +9.0R, 2025 +3.0R.

Findings:
- The edge exists only on NAS100 M5 at the NY open (Harry's own market). Bootstrap P(edge <= 0) = 2.7%, before allowing for the 48 variants tested.
- The D1+H4 direction adds nothing: trading AGAINST the bias gives +0.155R/trade, the same as with it. Days where D1 and H4 agree are better than mixed days (about +0.16R vs +0.01R), whatever direction you take.
- The real win rate is 59%, not the 70%+ claimed. His discretionary "story" and zones are not in the rules.
