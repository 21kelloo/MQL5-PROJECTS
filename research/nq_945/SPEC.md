# 9:45 New York one-direction test: rules fixed before running

Source: an Instagram reel. One micro Nasdaq contract. At 9:45 New York, "one line" decides long or short. Stop and
target are set at entry and never moved. Exit at the close. The line is not disclosed, so three common lines are
tested. Everything below was written before any result was seen and is not changed afterwards.

## Data
Dukascopy US100 one-minute BID and ASK, 2020-01-02 .. 2026-10-30 (`data/dukascopy/M1/US100`). UTC is converted
to New York time (`America/New_York`, so daylight-saving changes are handled).

## Signal at 9:45
The signal price is the mid close of the 09:44 bar, i.e. the price at 09:45:00.

| Line | Long if the signal price is | Short if |
|---|---|---|
| ORM | above the midpoint of the 09:30–09:44 range (mid prices) | below |
| VWAP | above session VWAP from 09:30 (mid typical price, Dukascopy tick volume) | below |
| PDC | above the previous session's close (mid close of the last bar before 16:00 on the prior trading day) | below |
| LONG | control: always long | — |

If the signal price equals the line exactly, no trade.

## Trade
- Entry at the open of the 09:45 bar: longs at the ask, shorts at the bid.
- Stop and target are a fixed share of the entry price, because the index rose from about 10,000 in 2020 to
  29,000 in 2026. 30 points at 29,000 is about 0.10 %.
  - Stop: 0.10 %, 0.20 %, 0.30 % of entry.
  - Target: 0.5×, 1× or 2× the stop.
  - 9 stop/target pairs per line.
- Longs exit on the bid, shorts on the ask. A bar that touches both the stop and the target counts as a stop
  (pessimistic). A bar that opens beyond the stop exits at that open.
- If neither is hit, the trade exits at the open of the 16:00 bar, or at the last bar of the day on early-close days.
- One trade per day. Skip the day if any bar between 09:30 and 09:45 is missing.

## Costs
The real Dukascopy spread at every tick (about 1.4 points at 09:45), nothing else. A CME micro (MNQ) has a
0.25-point spread plus about $1–2 of fees per round trip, which is about 0.5–1 point, so the costs are of a similar size.

## Reported
- Per line and stop/target pair: trades, win %, profit factor, average R, net R, max drawdown in R, net R per year.
- Share of the 9 pairs that are positive, per line and per year.
- Chance of 15 or more wins in a run of 18 trades, taken from the actual trade sequences of the 1:1 variants.
- Pass mark for "a real edge": the line must beat the always-long control and be positive in most pairs and most
  years. One good pair on its own does not count.
