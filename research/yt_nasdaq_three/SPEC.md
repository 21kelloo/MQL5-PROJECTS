# SPEC — three Nasdaq day-trading strategies from YouTube (MNQ)

Pre-registered 2026-12-03 before any result. Requested by Elyse (three video transcripts):
1. "Can Day Trading Really Be Profitable?" (Zarattini & Aziz, 2023) — 5-minute opening-range candle on QQQ.
2. Follow-up video: same strategy with a stop of 10 % of the average daily range, hold to the close, run on micro Nasdaq futures.
3. "Beat the Market" (Zarattini, Aziz, Barbon, 2024) — noise-band intraday momentum, which the video found works on the Nasdaq only.

Nothing is tuned. Each rule below is written from the transcripts; where they leave a detail open, the choice is stated here.

## Data and costs (nothing bought)
- MNQ continuous one-minute trades, Databento GLBX.MDP3, additive back-adjusted, 2019-05-06 → 2026-11-18.
- Engine: `research/sapsan_futures/sf.py`. Market and stop fills get 1 tick (0.25) of adverse slippage, limit targets fill
  at the level. Stop and target touched in the same minute: the stop counts. $2.00 commission per micro contract round turn,
  $2 per point.
- Times are New York (ET). Regular session (RTH) = 09:30–16:00 ET. Every position is closed at the open of the 15:59 ET minute.
- Because prices are additive back-adjusted, every "percent of price" in the videos is used in **points** instead
  (moves are measured in points from the open, over the last 14 sessions).

## A — ORB5 paper version
- Opening candle = one-minute bars 09:30–09:34 ET (needs at least 4 of the 5). Close > open → long, close < open → short, equal → no trade.
- Market entry at the open of the 09:35 minute. Stop = the candle's low (long) / high (short). If the entry is already
  past the stop, no trade. Target = 10 × risk. Otherwise flat at 15:59. One trade a day.

## B — ORB5 wide stop (video's surviving version)
- Same direction and entry as A. Stop = entry ∓ 0.10 × ATR, ATR = simple average of the last 14 completed RTH true
  ranges (high − low, extended to the previous RTH close). No target, flat at 15:59. One trade a day.

## C — Noise band ("Beat the Market")
- O = open of the 09:30 minute; C1 = previous session's RTH close (close of the 15:59 minute).
- For each minute m from 09:30: move(m) = |close of minute m − O|. σ(m) = average of move(m) over the 14 previous sessions (all 14 needed).
- Upper band UB(m) = max(O, C1) + σ(m); lower band LB(m) = min(O, C1) − σ(m) (a gap alone does not trigger a trade).
- VWAP from 09:30 using typical price × volume.
- Checks at 10:00, 10:30, … 15:30 ET, using the close P of the minute just before the check time:
  - Holding long: exit if P ≤ max(UB, VWAP). Holding short: exit if P ≥ min(LB, VWAP).
  - Then, if flat (or just exited): P > UB → long; P < LB → short (a long can reverse straight into a short and vice versa).
  - Orders are market orders at the open of the check minute. No stop between checks. Flat at 15:59.
- Size: one contract. To compare with A/B and with SAPSAN, 1 R for C = the median, over all trades, of the distance from the
  entry to the exit level (max(UB,VWAP) for longs, min(LB,VWAP) for shorts) at entry, × $2 (fixed for the whole test).

## Judgement (each strategy on its own)
- **Pass:** profit factor ≥ 1.10 and net > 0 after costs in **both** halves: H1 2019-05-06 → 2022-12-31, H2 2023-01-01 → 2026-11-18.
- **Elyse's recovery rule (2026-12-03):** report the longest time under water and the number of spells over 60 days.
  A strategy is only worth adding if it passes AND, added to SAPSAN, it does not make the portfolio's longest time under
  water or its count of >60-day spells worse.
- **Portfolio test:** SAPSAN = latest Tickmill MT5 backtest without Liquidity Hunter (2020-01 → 2026-11-18). Daily return
  = that day's net ÷ the previous day's equity. The new strategy adds R × the SAPSAN base risk per R (estimated from the
  backtest as the median risk ÷ equity of Vault Break trades, multiplier 1). Also report the daily correlation with Vault
  Break, since C is close to SAPSAN's Vault Break idea.
- Not tested (not pre-registered): the follow-up video's "candles 4–6 also work", TQQQ/QQQ versions, the 50 % QQQ mix.
