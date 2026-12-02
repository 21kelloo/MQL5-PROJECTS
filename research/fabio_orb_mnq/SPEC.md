# SPEC — Fabio's NY 30-minute opening-range breakout (reel, 2026-12-03)

Pre-registered before any result. Reel: "first 30 minutes of the New York session; a 5-minute candle closes above the
range high -> long; stop below the range low; target 1x risk; (improvement) remove the delta filter; size so every trade
risks the same dollar amount: net $170k -> $317k."

## Data / costs (same engine as research/sapsan_futures)
Databento MNQ continuous 1-minute (trades, additive back-adjusted), 2019-05-06 -> 2026-11-18. No order-flow data, so the
delta filter cannot be tested (the reel's improved version drops it anyway). Costs: $2 per micro contract round turn,
1 tick (0.25) adverse slippage on market entries and stop exits; target fills at the level.

## Rules
- Range = high/low of 09:30-09:59 ET (one-minute bars). Days with fewer than 20 range minutes are skipped.
- From 10:00 ET, on 5-minute bars (10:00-10:05, ...): first close above the range high -> buy at the open of the next
  minute; first close below the range low -> sell. **One trade a day** (first signal only).
- Stop: the other side of the range (long: range low; short: range high). Target: 1 x (entry - stop).
- Signals only from bars closing by 15:45 ET; any open trade is closed at 15:59 ET (flat before the cash close).
  Same-minute stop and target -> stop counts; only the stop is checked in the entry minute.
- **Main test: both directions** (standard ORB). Also reported: long only (the reel only describes the long side).

## Sizing comparison (the reel's claim)
- A: fixed size, 1 MNQ per trade ($ result = points x $2 - costs).
- B: fixed $ risk per trade = every trade 1 R (result in R after costs).
- Dollar view of B at $500 risk: contracts = floor(500 / (stop points x $2)), skip if 0. For a like-for-like comparison A
  is scaled to K contracts, K = round(500 / (median stop points x $2)) over all trades.

## Pass rule
PF >= 1.10 and net > 0 in both halves, 2019-05 -> 2022-12 and 2023-01 -> 2026-11, for version B (fixed risk), after costs.
