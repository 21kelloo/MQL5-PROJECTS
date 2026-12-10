# Liquidity Hunter own set — VOLATILITY FILTER test — pre-registered

Written **2026-12-09, before any filtered run existed.** Motivation (post-hoc finding, regime_posthoc.py): on Vantage ticks 2026 the
baseline earned +1.64R/day on the wildest 25% of days vs +0.17R/day on the quietest 25%; monthly net R vs average daily range r = 0.80;
no link to gold's direction (r = 0.21) or tick activity (r = 0.11). Idea: only place new orders when gold is volatile.

## The volatility tools (all computable live in MQL5 at order time, no look-ahead)
Ranges are measured on BID, in % of price ((high-low)/mid), so the same level works at $1,500 and $4,500 gold.
- **A. ADR5** — average daily range of the last 5 COMPLETED server days (server day = Vantage NY+7 day, 00:00-24:00).
  MQL5: mean over i=1..5 of (iHigh(D1,i)-iLow(D1,i)) / ((iHigh+iLow)/2).
- **B. ADR14** — same, last 14 completed days (slow, the classic ATR(14) idea without gaps).
- **C. HR24** — average range of the last 24 COMPLETED H1 bars (reacts within the day).
The filter only blocks NEW pending orders while the measure is below the threshold. Open positions and orders already placed are
managed exactly as before. Everything else = your set, unchanged (SPEC.md / SPEC_v2_ticks.md, no offset, no SL squeeze).

## Thresholds (frozen from the training data, not tuned by hand)
For each tool: the 20th, 35th, 50th, 65th and 80th percentile of its values over all session minutes of the TRAIN window.
3 tools x 5 thresholds = 15 filters + the unfiltered baseline.

## Data and windows
- Main: Vantage raw XAUUSD+ ticks. **TRAIN 2026-01-01 -> 2026-06-30. TEST 2026-07-01 -> 2026-12-08.** Fresh $10,000 each, 5% risk.
- Confirmation 1: Dukascopy ticks (real ask), full 2026, baseline vs the selected filter.
- Confirmation 2: Dukascopy M1 candles 2020-2025 (lh_sim.py, same frozen threshold), year by year. Kept on its own report page
  (candles and ticks are never mixed).

## Selection (TRAIN only)
Highest TRAIN return % among the 15 filters and the baseline with PF(R) > 1.1 and >= 150 trades. If the baseline is highest,
no filter is selected and the verdict is "no improvement".

## Reported for every run
Trades, return %, max DD %, net R, PF, win %, **edge per trade in points** (net R / trades x 400), net R after an extra
10 and 20 points of execution cost per trade (0.025R / 0.05R per trade — the live costs the diagnosis pointed to),
days traded, month-by-month R. Bootstraps (10,000) on TEST for baseline and selected.

## Verdict rule (fixed now)
"The volatility filter wins" only if the selected filter, on TEST, has: return > baseline, PF > baseline PF, max DD <= baseline
max DD, larger edge per trade in points, net R after +20 points/trade > baseline's, median day-bootstrap > 0;
AND on Dukascopy ticks 2026 its PF >= baseline PF; AND on candles 2020-2025 its PF >= baseline PF in at least 4 of 6 years.
