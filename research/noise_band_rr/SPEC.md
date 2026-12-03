# SPEC — noise band with a fixed stop and fixed RR, on US100, GER40 and gold

Pre-registered 2026-12-03 before any result. Requested by Elyse after `research/yt_nasdaq_three` (noise band "C",
rejected for SAPSAN): test the noise band with a fixed stop and fixed take-profit instead of holding, on gold and GER40
as well as the Nasdaq, and on gold without a US-open start time.

## Data (nothing bought)
Dukascopy one-minute BID + ASK (UTC), `fxresearch/duka`: US100 (`US100_M1A`), GER40 (`GER40_M1L`), XAUUSD (`XAUUSD_M1L`).
Test period 2014-01-01 → 2026-10-30 for all three. The tick volume of the data is used for VWAP (stand-in for real volume).

## Session anchor (assumption — Elyse did not pick one; stated in the report)
| Market | Anchor (open O) | Checks every 30 min | Flat at |
|---|---|---|---|
| US100 | 09:30 New York | 10:00 → 15:30 NY | 15:59 NY |
| GER40 | 09:00 Frankfurt | 09:30 → 17:00 Frankfurt | 17:29 Frankfurt |
| XAUUSD | 18:00 New York (CME day open, no US-open start) | 18:30 → 16:30 NY next day, all day | 16:59 NY |
Gold sessions are labelled by the day they end; only Monday–Friday labels are traded.

## Band (unchanged from the paper version)
C1 = previous session's close (close of its last minute). move(k) = |close at minute k − O|, σ(k) = average of move(k) over
the last 14 sessions that have at least 80 % of their minutes. UB = max(O, C1) + σ, LB = min(O, C1) − σ. VWAP from the
anchor (typical price × tick volume). At each check, P = bid close of the minute before the check.
**One trade a day** (assumption — not picked by Elyse): the first check with P > UB → buy, P < LB → sell, market at the
open of the check minute (ask for buys, bid for sells). No more trades that session.

## Stops (all six, as Elyse asked) — levels taken at the entry check
- S1 band/VWAP: long max(UB, VWAP), short min(LB, VWAP)
- S2 opposite band: long LB, short UB
- S3 half the band width from the entry: 0.5 × (UB − LB)
- S4 one band width from the entry: 1.0 × (UB − LB)
- S5 0.5 % of the entry price
- S6 1 % of the entry price
No trade if the stop is on the wrong side or the risk is ≤ 2 × the spread at entry.

## Targets
TP = entry ± RR × risk, RR ∈ {0.5, 1, 1.5, 2, 2.5, 3, 4}. 6 stops × 7 RR = 42 variants per market.

## Fills and costs
Longs exit on the bid, shorts on the ask. Stop: at the stop price, or the minute's open if it gapped through. Target: at
the target price. Stop and target in the same minute: stop. In the entry minute only the stop is checked. Not out by the
flat time: market exit at that minute's open. Commission per round trip: XAUUSD 0.07 (price units), indices 0 (as in
`research/sapsan_bidask`). R = (P&L after commission) ÷ risk.

## Selection and judgement (no overfitting)
- In-sample 2014-01-01 → 2019-12-31 only: eligible = PF ≥ 1.10, net R > 0, ≥ 100 trades. Plateau score = average IS PF of
  the variant and its RR neighbours (same stop, next lower and next higher RR). The eligible variant with the highest
  plateau score is chosen. None eligible → that market fails.
- Judged on out-of-sample 2020-01-01 → 2026-10-30 only: **pass = PF ≥ 1.10 and net R > 0.** The full grid is reported.
- Elyse's recovery rule: for a passing market, add it to SAPSAN (Tickmill MT5 backtest without LH, same method as
  `research/yt_nasdaq_three/portfolio.py`, 2020-01 → 2026-10-30). Keep only if the portfolio's longest time under water and
  its count of > 60-day spells both do not get worse.
