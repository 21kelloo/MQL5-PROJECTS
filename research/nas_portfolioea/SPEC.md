# PortfolioEA NAS strategies (ORB Trial 39 / 16 / 6, VWAP Pullback) on Dukascopy US100: rules fixed before running

Question: do the four Nasdaq strategies of `PortfolioEA` (the user's demo EA) have an edge on Dukascopy US100
bid/ask data, 2013–2026, and what would they add to SAPSAN 1.20 (+ Liquidity Hunter 2.5X)?
Everything below is written before any result and is not changed afterwards.

## Source of the rules
- `PortfolioEA/Strategies/ORB_Engine.mqh`, `ORB_TrialParams.mqh`, `VWAP_PullbackEngine.mqh` (repo copy).
- The user's "original" `PortfolioEA.mq5` only selects which engines run and the risk; the rules live in those files.
- The gold engines (SmashDay, GoldSpring) are excluded.

## Data
- Dukascopy US100 (USATECHIDXUSD) M1 BID+ASK, 2013-05 .. 2026-11-13: the repo CSVs plus Nov 2026 from the datafeed.
- Server time = New York + 7 h (Vantage). The EAs use fixed server times that assume this (16:30 = 09:30 New York).
- M5 / M15 bars are built from BID M1 bars (MT5 charts are BID).
- VWAP uses Dukascopy bar volume. MT5 uses tick volume, so the VWAP line can differ slightly from the broker's.

## ORB (one engine; the three trials differ only in SL/TP and trade cap)
- **Opening range:** the high and low of the M5 BID bars from 16:30 to 16:44 server.
- **Signal:** at the first tick of each new M5 bar from 16:45 server (that is, on the close of the previous bar):
  - No open position of this trial.
  - Previous M5 close > range high → buy at the ASK; close < range low → sell at the BID.
  - The same day can trigger again after a trade closes, as long as the caps allow.
- **Entry window:** the processing time must be ≥ 16:45 and < 22:30 server.
- **Exits:** force close at 22:55 server (at that minute's open).

| | Trial 39 | Trial 16 | Trial 6 |
|---|---|---|---|
| Stop | 50 points | 90 points | 50 points |
| Target | 1.2 × stop = 60 points | 65 points | 0.8 × stop = 40 points |
| Max trades a day | 4 | 2 | 4 |
| Max losing trades a day | 2 | 2 | 2 |

## VWAP Pullback
- **VWAP:** session VWAP of M15 BID bars from 16:30 server. Typical price = (H+L+C)/3, weighted by volume.
- **Bias (every new M15 bar):**
  - Needs the bar 5 back to start at or after 16:30.
  - pct = (close of bar 1 − close of bar 5) / close of bar 5 × 100.
  - Long bias: close1 > VWAP(through bar 1), VWAP rising (vs through bar 2), and pct ≥ 0.10. Short bias: the mirror image.
  - A change of bias re-arms "waiting for pullback".
- **Entry (every new M5 bar, while waiting):**
  - Long: the previous M5 bar is bearish (close < open) and its close is above the live VWAP. The live VWAP includes the
    forming M15 bar up to that tick. Short: the mirror image.
  - Market entry at the ASK (long) or BID (short). The engine re-arms for the next pullback straight away.
- **Entry window:** 17:30 to 22:30 server. Max 4 trades a day. Max 2 losses in a row (a win resets the count).
- **Exits:** stop 80 points; target 40 points (long) or 50 points (short); force close at 22:55 server.
- **Daily reset:** at the first tick at or after 16:30 server on a new server date. Bias and state are cleared.

## Execution model
- Every rule is checked at the open of each M1 bar.
- Longs exit on the BID, shorts on the ASK. If the stop and the target are both inside the same M1 bar, the stop is
  taken first. A gap through a level exits at the open. An entry bar can also be the exit bar.
- No commission on the index CFD (as in the SAPSAN US100 tests). The real Dukascopy spread is paid on every trade.
- R = the stop distance: 50, 90, 50 and 80 points.

## Reported
- Per strategy and period (2013-05..2019, 2020..2026-11): trades, win %, profit factor, net R, R per year,
  max drawdown in R, positive years.
- Also 2025-01 .. 2026-08: the window of the original Python out-of-sample test on NQ futures. Only the shape is
  compared (win rate, profit factor, trade count), because NQ futures and the US100 CFD differ.
- Daily-R correlation with SAPSAN 1.20 + LH 2.5X, and the combined R/yr, drawdown and pass rate with each strategy
  added at weight 1 (same functions as `research/goldx9_presets/with_ce50`).
- Where the demo account traded the same strategies, a trade-by-trade check.

## Pass mark
- A strategy **passes** if its profit factor is ≥ 1.10 and its net R is > 0 in both 2013–2019 and 2020–2026.
- Adding it to SAPSAN 1.20 is only recommended if it passes and the combined portfolio's return/drawdown and pass rate
  do not get worse.
- Failures are reported in full.
