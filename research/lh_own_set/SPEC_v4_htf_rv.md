# Liquidity Hunter — higher-timeframe swings + relative-volatility switch + fewer positions — pre-registered

Written **2026-12-09, before any run of these settings.** Requested by the user after SPEC_v3 (volatility drives the edge; fixed
filters failed). Data: Vantage raw XAUUSD+ ticks (main), Dukascopy ticks (confirmation). Fills/exits on ticks as SPEC_v2_ticks.md.

## What changes (user's request, interpreted as written here)
1. **Swing timeframe:** M15, M30 or H1 bars (built from the bid ticks) instead of M1 — to avoid M1 noise.
2. **Swing size (left = right bars):** 25, 50 or 75. A level is used only if its high is STRICTLY above every high of the L bars to its
   left and the L bars to its right (lowest low likewise) — orders sit on clear extremes, never inside a range. Detected when the L-th
   bar to the right has closed (no look-ahead).
3. **Max open: 2 or 4** (positions; pending orders capped at the same number), instead of 7.
4. **Relative-volatility switch (RV):** RV = ADR5 / ADR63 — the average daily range of the last 5 completed server days divided by the
   last 63 (~3 months), both in % of price, BID. New orders only when RV >= k. k in {off, 0.9, 1.0, 1.1, 1.25}.
   Daily ranges come from Dukascopy data (M1 candles 2025 + ticks 2026) so the 63-day history exists from 1 Jan 2026; SPEC_v3 showed
   Vantage and Dukascopy daily ranges agree (median ADR 2.36% vs 2.37%). In MQL5: the same from iHigh/iLow(PERIOD_D1, 1..63).
Unchanged: stop orders exactly at the swing (no offset), session 03:00-21:00 server, SL 400 / TP 10,000, trailing 50/20 on every tick,
23 h expiry, 5% risk on 400 points, $6/lot, duplicate guard, wrong-side rejection.

## Stage A — 3 timeframes x 3 swing sizes x 2 max-open x 5 RV = 90 combinations, SL 400 (no squeeze)
**TRAIN 2026-01-01 -> 06-30, TEST 2026-07-01 -> 12-08**, fresh $10,000 each. Reference: your old set (M1, 50, max 7, no RV).
Selection on TRAIN only: highest TRAIN return % with PF > 1.1 and >= 50 trades.

## Stage B — SL squeeze on the Stage-A winner
Squeeze to S in {200, 150, 100, 60, 40} points on the first tick after the fill (as SPEC_v2_ticks.md; lot still on 400).
Selection on TRAIN by the same rule (S = 400 included). Stress: 500 ms latency on the final choice.

## Reported
Trades, return %, max DD %, net R, PF, win %, edge per trade (points), net R after +10 / +20 points cost per trade, days traded.
Bootstraps on TEST for the reference, Stage-A winner and final. Confirmation: final vs reference on Dukascopy ticks 2026.

## Verdict (fixed now)
"The new design wins" if the final choice on TEST: return > reference, PF > 1.1 and > reference PF, edge per trade >= 30 points,
net R after +20 points/trade > 0, median day-bootstrap > 0, positive at 500 ms latency; AND on Dukascopy ticks 2026 PF > 1.0.

## Amendment 1 (2026-12-09, after a smoke test of trade COUNTS only, before any grid run)
With the old 23 h expiry, higher-timeframe swings almost never fill (Jan-Feb, max 4: M15/25 = 32 trades, H1/75 = 1), because an
H1 swing with 75 right-bars is only confirmed ~3 days after it forms. **User's decision: a pending order has no time expiry; it stays
until filled or until a NEW swing on the same side is detected, which cancels it** (the new one is placed if session/RV/max-open allow).
The reference (your old M1 set) keeps its 23 h expiry. Minimum trades for selection stays >= 50 in TRAIN.
