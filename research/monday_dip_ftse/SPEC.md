# Monday dip, FTSE 100 hourly (Strategylab reel Derxl2mFa7u, 2026-10-19) — pre-registered test spec

Written **before any result was seen** (2026-12-09). Later changes go in README.md with the reason; originals kept.
Source: instagram.com/reel/Derxl2mFa7u (rules read from the on-screen chips; audio transcribed locally).

## Strategy (as published) — longs only, hourly
- Rule 1: Mondays only + "index weak" + RSI(14) below 40 -> buy. Stop 2.5 ATR, target 2x risk, out after 24 h.
- Rule 2: price "far below" its 40-hour average + RSI below 35 -> buy. Stop 2 ATR, same target, same 24 h limit.
- Rule 3: secret (not tested).
- Author's numbers since 2017 (rules 1+2+3): 1,908 trades, 50.8% wins, +312.9% at 0.75% risk, max DD 12%.
  Author: "I chose these thresholds on the same years I tested." Claims the Monday dip also shows on DAX/S&P/Nasdaq.

## Assumptions (not in the reel; stated to the user before running)
- "Index weak" = bid close below the previous trading day's last close.
- "Far below its 40-hour average" = close < SMA(40) - 2 x ATR(14). (Grid 1.0-3.0 ATR in robustness.)
- RSI(14), ATR(14) Wilder on hourly BID closes; "Monday" in the market's local time (London for UK100).
- Entry at the next hourly bar open (ask). Stop and target on bid. If one hourly bar touches both, the stop is taken
  (hourly data only — conservative). Time exit at the first bar open >= entry + 24 h.
- Each rule holds at most one position at a time; the two rules may be open together (0.75% risk each).
- Cost: Dukascopy spread; stress + 1 index point per fill.

## Data
Dukascopy hourly BID+ASK: UK100 (GBRIDXGBP, fetched on this PC 2016-01 -> 2026-10, 2016 = warm-up only); GER40,
US500, US100, US30 from data/dukascopy/H1 (from 2013).

## Runs
1. UK100 2017-01-01 -> 2026-10-30: rule 1, rule 2, combined. $ curve at 0.75% risk compounding from $10,000.
2. Same rules on GER40, US500, US100, US30, 2017-2026, and 2013-2016 as out of sample.
3. Is Monday special? Rule 1 run on each other weekday.
4. Threshold grid: RSI1 35/40/45, RSI2 30/35/40, far 1.0/1.5/2.0/2.5/3.0 ATR, stops +-0.5 ATR (distribution).
5. Luck: same number of trades at random hours (same exits), 1,000 runs. Bootstraps (10,000), shuffles.
6. Fragility: without best 5%; longest losing streak; longest time without a new equity high.

## Verdict rule (fixed now)
"Passes" = combined rules on UK100 positive net R with PF > 1.1 after spread + 1 point per fill, AND median
day-bootstrap path positive, AND beats the 95th percentile of random entry, AND positive on at least 2 of the 4
other indices in 2017-2026. Time under water reported against the 2-month recovery criterion.
