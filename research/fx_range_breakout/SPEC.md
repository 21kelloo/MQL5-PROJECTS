# SPEC — SAPSAN range breakout (RangeDE40 / RangeNAS rules) on forex pairs

Pre-registered 2026-11-27 before any result. Requested by Elyse: run our range breakout on GBP/USD, EUR/USD, USD/JPY
(EUR/JPY and other pairs later if Dukascopy data can be downloaded). Choices made with her: the SAPSAN London range
plus an Asian range; tune stop loss / take profit on an in-sample period and confirm on an out-of-sample period.

## Data (Dukascopy only)
Dukascopy one-minute BID+ASK candles: EUR/USD and GBP/USD 2020-01-01 → 2026-10-30; USD/JPY 2013-01-01 → 2026-11-13.

## Time
Server time = New York time + 7 h (SAPSAN's broker clock). Trading day = server date; days falling on Saturday or Sunday are dropped.

## Ranges (judged separately)
- **LON** (SAPSAN default): range 08:00 → 11:00 server (01:00 → 04:00 NY). Orders placed at 11:00 server.
- **ASIA**: range 00:00 → 08:00 server (17:00 → 01:00 NY). Orders placed at 08:00 server.
- Both: close everything at 18:00 server (11:00 NY): open of the first minute bar at or after 18:00. Unfilled orders are cancelled then.
- Range high/low from BID prices of the range minute bars. Days with fewer than 60 % of the range's minutes are skipped.

## Trade rules (as SAPSAN RangeDE40)
- Buy stop at the range high, sell stop at the range low, both directions, one trade a day (the first fill cancels the other).
- Entry triggers when the BID crosses the level; a long fills at max(level, bid open) + that bar's opening spread (ask);
  a short fills at min(level, bid open). If both levels are hit inside one minute bar, the one nearer the bar's open is taken.
- Stop loss: opposite side of the range, or the range middle (variant). Long SL hit when BID ≤ SL, short when ASK ≥ SL;
  fill at the level or the gap price.
- Take profit: none (hold to 18:00) or RR × (entry − SL). Long TP when BID ≥ TP, short when ASK ≤ TP.
- In the entry bar only the stop loss is checked. If SL and TP are both inside one later bar, the SL counts (conservative).
- Costs: Dukascopy spread in every fill plus $7 per 100k lot round turn (EUR/USD, GBP/USD 0.7 pip; USD/JPY 0.007 × price pips).
  Results in R (1 R = entry-to-SL distance at the fill; commission is deducted in R).

## Grid (12 variants per pair and range)
SL ∈ {opposite, middle} × TP ∈ {none, 0.5, 1, 1.5, 2, 3} R.

## In-sample / out-of-sample
- EUR/USD, GBP/USD: IS = 2020-01-01 → 2023-06-30, OOS = 2023-07-01 → 2026-10-30.
- USD/JPY: IS = 2013-01-01 → 2019-12-31, OOS = 2020-01-01 → 2026-11-13.

## Selection (in-sample only, per pair and range)
1. Eligible: IS profit factor (in R, after costs) ≥ 1.10 and net R > 0.
2. Plateau score = average IS profit factor of the variant and its TP neighbours with the same SL mode
   (e.g. TP 1R → 0.5R, 1R, 1.5R; "none" neighbours 3R). The eligible variant with the highest plateau score is chosen.
3. If no variant is eligible, the pair/range fails in-sample and nothing is chosen.

## Pass rule
The chosen variant passes if its OOS profit factor ≥ 1.10 and OOS net R > 0 (after costs).
All 12 variants' OOS results are published too, so nothing is hidden; only the pre-chosen one counts.
Also reported: trades, win %, average R, max drawdown in R, results per year.

## Amendment 1 (2026-11-27, before running it) — no OCO: both orders stay live
Requested by Elyse after seeing the OCO results above. The first fill no longer cancels the other order.
- The buy stop and the sell stop each fill at most once per day; an order is never re-placed. Both are cancelled at 18:00 if unfilled.
- Each position has its own stop loss / take profit as before; all open positions close at 18:00. Needs a hedging account
  (with the opposite-side stop, the long's stop and the short's entry are the same price: in effect stop-and-reverse).
- Because the two orders no longer interact, each side is simulated on its own with the same fill rules and the trades
  are combined. Each filled order is one trade; stats in R per trade.
- Same 2 ranges, same 12-variant grid, same IS/OOS periods, same plateau selection on IS and same pass rule on OOS.
  Judged separately from the OCO version; the OCO results above are not changed.
