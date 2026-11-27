# SPEC — US30 range breakout with an ATR offset ("vault break"), % or opposite-edge stop, OCO or not

Pre-registered 2026-11-27 before any result. Idea from Elyse: US30 makes explosive one-way moves but our breakouts lose
on it; place the breakout order beyond the range by an ATR offset, test with and without OCO, stop = % of price or the
opposite edge. Elyse agreed to hourly data (no exact NY-open range).

## Data
Dukascopy US30 (USA30IDXUSD) **hourly** BID+ASK, used from **2018-04-01** to 2026-10-30. Dukascopy has no overnight
US30 hours (01:00–08:00 server) from 2015-05 to 2018-03, so earlier years are not used.

## Time
Server time = New York + 7 h. Trading day = server date; Saturday/Sunday dropped. Hour bars are labelled by their open.

## Setups (4, judged separately)
- Range **LON** 08:00–11:00 server (bars 08, 09, 10), or **ASIA** 01:00–08:00 server (bars 01–07; the market is shut 00:00–01:00).
- Close at **18:00** server (11:00 NY, SAPSAN close) or **23:00** server (16:00 NY, US cash close): open of that hour's bar.
- Orders live from the range end until the close hour. A range needs ≥ 60 % of its hourly bars; otherwise the day is skipped.

## Grid per setup (30 variants)
- Entry offset beyond the range: {0, 0.1, 0.25, 0.5, 1.0} × ATR. ATR = Wilder ATR(14) of the daily bars (server days,
  BID), using only days completed before the trading day. Buy stop = range high + offset, sell stop = range low − offset.
- Stop loss: opposite edge of the range (not offset), 0.5 % of the fill price, or 1 % of the fill price.
- OCO (first fill cancels the other) or no OCO (each order fills at most once a day, hedging).
- No take profit: hold to the close hour.

## Fills (hourly bars)
- Entry triggers when the BID high (long) / BID low (short) of an hour bar reaches the level. Long fills at
  max(level, bid open) + that bar's opening spread; short at min(level, bid open). With OCO, if both levels are inside one
  bar, the one nearer the bar's open is taken.
- **Conservative stop rule:** the stop loss is checked in the entry bar itself (if the entry bar also reaches the stop, the
  stop counts) and in every later bar. Long stop when BID low ≤ SL, short when ASK high ≥ SL; fill at SL or the gap price.
- Exit at the close hour's open: BID for longs, ASK for shorts.
- Costs: the Dukascopy spread in every fill; no commission (index CFDs). Also reported, not part of the pass rule:
  results with 3 index points of extra slippage per round trip.
- Results in R (1 R = entry-to-stop distance at the fill).

## In-sample / out-of-sample
IS = 2018-04-01 → 2022-06-30, OOS = 2022-07-01 → 2026-10-30.

## Selection (per setup, in-sample only)
Eligible: IS PF ≥ 1.10 and net R > 0. Plateau score = average IS PF of the variant and its offset neighbours (same stop and
OCO mode). Choose the eligible variant with the highest plateau score.

## Pass rule
Chosen variant: OOS PF ≥ 1.10 and OOS net R > 0. With 4 setups tested, one pass alone is weak evidence; the
neighbouring variants and the per-year results are reported to judge it. All 120 variants are published.

## Amendment 1 (2026-11-27, before running it) — take profit
Requested by Elyse after the results above (all fail; extensions beyond the range tend to come back).
- Same 4 setups, offsets, stops, OCO modes, periods and fill rules, plus a take profit ∈ {0.5, 1, 1.5, 2, 3} R or none
  → 180 variants per setup (720 in total; the "none" rows are the original results).
- Long TP when BID high ≥ TP, short when ASK low ≤ TP; fill at TP or the gap price. TP is not checked in the entry hour;
  if SL and TP are both inside one later hour, the SL counts (conservative; hurts small TPs on hourly bars).
- Selection per setup: eligible IS PF ≥ 1.10 and net R > 0; plateau = average IS PF of the variant and its TP neighbours
  (order 0.5, 1, 1.5, 2, 3, none; same offset, stop and OCO mode); highest plateau chosen. Pass: OOS PF ≥ 1.10 and net R > 0.
- With 720 variants, a single pass is weak evidence: the neighbouring cells and the per-year results decide whether it is usable.
