# Pre-market box breakout, Nasdaq (Strategylab reel DgqTVpQR2xv, 2026-12-07) — pre-registered test spec

Written **before any result was seen** (2026-12-09). Later changes go in README.md with the reason; originals kept.
Source: instagram.com/reel/DgqTVpQR2xv (audio transcribed locally with faster-whisper; frames checked).

## Strategy (as published)
- Box = high and low of the pre-market 09:00-09:30 New York time.
- After 09:30, as soon as a 5-minute candle closes outside the box, trade in that direction.
- Stop on the other side of the box. Target 3R. If neither is hit, close at the end of the day.
- If nothing has broken out by 10:30, no trade that day.
- Author's filter: longs only when SMA50 > SMA200 on the 15-minute chart; shorts only when below.
- Author's numbers (10 years Nasdaq, after 1 point cost per trade, with filter): 1,171 trades, 37.3% wins,
  expectancy +0.17R, PF 1.26, max drawdown 26R (41R without filter); halves 2016-2022 and 2023-now both positive;
  16 versions (target 2.5-4R x close time) all positive.

## Assumptions (not in the reel; stated to the user before running)
- Box from BID M1 bars 09:00-09:29 (needs >= 25 of 30 minutes, else no trade). Signals on BID 5-min closes.
- Breakout window: 5-min bars closing 09:35 ... 10:30 inclusive. Only the FIRST breakout of the day counts; if the
  trend filter blocks it, no trade that day (variant: first breakout allowed by the filter — robustness only).
- Entry at the next 5-min bar open: long at ask, short at bid. One trade per day.
- 15-min SMA50/200 on BID closes of all available 15-min bars (24h), last 15-min bar closed at or before the signal.
- Exits checked on M1 in time order (long exits on bid, short on ask; gaps fill at the worse price). If one M1 bar
  touches both stop and target, the stop is taken. End of day = 15:55 bar open.
- Cost: Dukascopy spread + 1 index point per trade (0.5 per fill) as the author; stress +1 and +2 points per fill.

## Data
Dukascopy US100 M1 BID+ASK (repo data/dukascopy/M1), 2013-05-22 -> 2026-10-30. CFD, not futures.

## Runs
1. Author's window 2016-01-01 -> 2026-10-30, unfiltered and filtered; his halves 2016-2022 and 2023-2026.
2. Out of sample 2013-05-22 -> 2015-12-31 (before his data).
3. His 16 versions: target 2.5/3/3.5/4R x close 12:00/14:00/15:00/15:55 (distribution, not for picking).
4. Other markets, same rules: US500 (same times), GER40 (box 08:30-09:00 Frankfurt, deadline 10:00, flat 17:25).
5. Luck: same entry times, random direction, 1,000 runs. Bootstrap trades and days (10,000), order shuffles.
6. Fragility: without the best 5% of trades; longest losing streak; longest time without a new equity high.

## Verdict rule (fixed now)
"Passes" = filtered version positive net R with PF > 1.1 after spread + 1 point per trade in BOTH 2016-2022 and
2023-2026, AND positive in 2013-2015, AND median day-bootstrap path positive, AND beats the 95th percentile of
random direction. Time under water reported against the 2-month recovery criterion.
