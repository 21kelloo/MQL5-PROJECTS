# Viewer Nasdaq trend strategy (Algovibes, 2026-12-06) — pre-registered test spec

Written **before any result was seen** (2026-12-09). Rules below are fixed; any later change is logged in README.md
with the reason, and the original run is kept.

Source: Algovibes video "A Viewer Built a Day Trading Strategy I Couldn't Break" (youtu.be/vP9YNnrftiA), rules as
published in the video description. Transcript not used (YouTube refused the subtitle download).

## Strategy (as published)
5-minute candles, New York time. Long when ALL are true on a closed 5-min bar (shorts mirrored):
1. Close above a **rising** 16-period moving average.
2. Close breaks the high of the previous 8 candles (close > max(high[1..8])).
3. Kaufman efficiency ratio over 20 candles > 0.40.
4. Close outside the noise band (above upper band for longs).
5. Signal bar closes between 09:40 and 15:00 NY.
Exits: initial stop 2 x ATR(14); trailing stop 3.5 x ATR(14); always flat at 15:55 NY.

## Assumptions (not in the description; stated to the user before running)
- "Average" = SMA(16) of closes; "rising" = SMA now > SMA one bar ago. (EMA checked in robustness only.)
- Noise band as in Zarattini, Aziz & Barbon (2024): for each minute-of-day t, sigma_t = mean over the last 14
  sessions of |close_t / open_day - 1|; upper = max(open_day, prev_close) x (1 + sigma_t),
  lower = min(open_day, prev_close) x (1 - sigma_t). Reuse the repo's noise-band code **with the half-day history
  fix** (see research/noise_band_rr). Day open = 09:30 NY bar open.
- ATR(14) on 5-min bars, Wilder. ER = |close - close[20]| / sum(|close - close[-1]|, 20 bars).
- Entry at the next 5-min bar's open (long at ask, short at bid). One position at a time; re-entry allowed the same day.
- Trailing: after each closed 5-min bar, long stop = max(current stop, highest high since entry - 3.5 x ATR);
  short mirrored. The initial 2 x ATR stop stays until the trail rises above it.
- Stops are checked on the M1 bars inside each 5-min bar, in time order (long exits on bid, short on ask; gaps fill at
  the worse price). The 15:55 exit is at the 15:55 bar open; a stop touched earlier in M1 order is taken first.
- Signals are computed on BID candles (MT5 charts bid). R = initial risk of the trade.
- No trading on days with fewer than 300 RTH minutes (half-days), unless the band history needs them (then they
  count as history only).

## Data
Dukascopy US100 (USATECHIDXUSD) one-minute BID+ASK candles from data/dukascopy/M1, resampled to 5 minutes, converted
UTC -> America/New_York. Start 2013-05-22 18:00 UTC (repo USE_FROM), end 2026-10-30 (last data). CFD prices, not
CME futures (the video used CME MNQ/NQ). Not MT5, Vantage or Tickmill data. Missing bars listed, never filled.

## Runs
1. **Replication window** 2020-01-01 -> 2026-10-30 (video's period; compare to his +197R, PF 1.40, 1,020 trades).
2. **Out of sample** 2013-05-22 -> 2019-12-31 (never tested by the author).
3. Exit variant B (author's "simpler exit"): initial 2 x ATR stop + flat at 15:55, no trailing. Both windows.
4. Other markets, same rules, both windows where data exists: US500, GER40 (GER40 on its own cash session
   09:00-17:30 Frankfurt, entries 09:10-17:00, flat 17:25 — stated adaptation). US30 has only H1 data: not tested.
5. Luck: same entry times with random direction, 1,000 runs (author used 100).
6. Overfitting: grid of SMA 12/16/20, breakout 6/8/10, ER 0.30/0.40/0.50, trail 3.0/3.5/4.0 (81 combos) — reported
   as a distribution, NOT used to pick settings.
7. Costs: Dukascopy spread (base); + 1 index point slippage per fill; + 2 points; commission $0 / $6 per lot RT.
8. Fragility: result without the best 5% of trades; bootstrap of trades and of whole days (10,000 each);
   trade-order shuffles (10,000) for drawdown distribution.
9. Portfolio fit: daily correlation with the SAPSAN strategies on US100 (RangeNAS, NasMom 5m, noise band) where
   their daily P&L series exist in the repo.

## Metrics
Equity curve (R and $ at 1% risk compounding, $10,000 start) first. Then net R, trades, win rate, profit factor,
avg/median R, max drawdown (R and %), longest time under water and number of spells over 60 days (standing
2-month recovery criterion), longest losing streak, yearly R, monthly returns.

## Verdict rule (fixed now)
"Passes" = positive net R after base costs + 1 point slippage in run 1 AND run 2, AND profit factor > 1.1 in both,
AND the median day-bootstrap path ends positive, AND the real result beats the 95th percentile of the random-
direction runs. Time under water is reported against the 2-month criterion and flagged (author reports 304 days).
