# SPEC — gold range breakout with a 1 % stop (SAPSAN range times)

Pre-registered 2026-11-27 before any result. Idea from Elyse: gold range breakout, but once the order fills the stop loss
is 1 % of the price instead of the opposite edge of the range.

Related earlier test: `research/gold_session_breakout` (range 03:05–06:05, 1 % stop, exit 18:55, no TP): 2020–26 PF 1.23,
2008–19 PF 1.05. This test uses the SAPSAN range times instead and adds a take-profit grid.

## Data
Dukascopy XAUUSD one-minute BID+ASK, 2008-01-01 → 2026-10-30 (`data/dukascopy/M1/XAUUSD`).

## Rules (same engine and fill rules as `research/fx_range_breakout/SPEC.md`, OCO, one trade a day)
- Server time = NY + 7 h. Ranges: **LON** 08:00–11:00, **ASIA** 00:00–08:00; orders at the range end; close at 18:00.
- Buy stop at the range high, sell stop at the range low; the first fill cancels the other.
- **Stop loss = 1 % of the fill price** (long: entry × 0.99; short: entry × 1.01). 1 R = that distance.
- Take profit grid: {0.5, 1, 1.5, 2, 3} R or none (hold to 18:00) → 6 variants per range.
- Costs: Dukascopy spread in every fill + $7 per 100 oz lot round turn ($0.07 per oz).
- Reference only (not part of the selection): the same ranges with the stop at the opposite edge, no TP.

## In-sample / out-of-sample
IS = 2008-01-01 → 2019-12-31, OOS = 2020-01-01 → 2026-10-30.

## Selection and pass rule (as in fx_range_breakout)
Eligible in-sample: PF ≥ 1.10 and net R > 0. Choose the eligible variant with the highest plateau score
(average IS PF of the variant and its TP neighbours; order 0.5, 1, 1.5, 2, 3, none). Pass: OOS PF ≥ 1.10 and net R > 0.
All variants are published. Also reported: trades, win %, avg R, max drawdown in R, results per year.
