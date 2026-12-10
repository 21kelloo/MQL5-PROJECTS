# Liquidity Hunter own set — results (M1 bid/ask edition)

Spec: SPEC.md (2026-12-06, unchanged). Results: results/runs.json, results/*.csv, report in research/REPORT_2026-12-09.html.

## Logged deviations from SPEC.md (with reasons)
1. **Data: Dukascopy XAUUSD M1 bid/ask candles instead of ticks** — user decision 2026-12-09 ("using ask bid data we have").
   Period 2020-01-01 -> 2026-10-30 (last candle in the repo), not "now".
2. **Intrabar price path**: MT5 "1 minute OHLC" model (bullish bar O-L-H-C, bearish O-H-L-C). SPEC run 6 (tick vs M1 fill
   model) cannot be run without ticks; it is replaced by a **path-flip run** (bullish O-H-L-C, bearish O-L-H-C) to show how much
   the result depends on the unknown order of prices inside each minute.
3. Spread: SPEC model kept (bid + random whole 8-11 points per minute, seed 1; seeds 2-10 = the SPEC's "10 spread re-draws").
   The Dukascopy-ask stress uses the real M1 ask candles.
4. Risk/stop orders exactly as the V2.4 code (checked 2026-12-09): SL/TP fixed points from the order price, lot from balance
   x 5% / (400 x $1), orders only on a new bar, inside the session, while < 7 positions and < 7 pending; duplicate guard 1 point;
   wrong-side orders rejected; 23 h expiry; trailing "pips" inputs are multiplied by _Point, i.e. they ARE points.
5. Max lot 100 per order (SPEC). With 5% compounding this cap binds after a few years, so later $ growth is linear in lots.

## Code findings (V2.4)
- `IsWithinTradingHours()` uses **TimeGMT()**. In the MT5 strategy tester TimeGMT() equals server time, so backtests trade
  03:00-21:00 *server* (Vantage) time — but **live it trades 03:00-21:00 GMT, 2-3 hours earlier**. Live and tester sessions differ.
- Pending orders are not deleted outside the session (`DeletePendingOrdersOutsideHours=false`), so orders placed before 21:00 can
  fill at the daily rollover, when spreads are widest.

## Tick test (SPEC_v2_ticks.md) — deviations logged 2026-12-09, before any grid result was seen
- **Main data source changed from Dukascopy ticks to Vantage raw-spread XAUUSD+ ticks** (user's decision: it is the account the set
  was run on). Exported read-only from the user's logged-in MT5 terminal (VantageMarkets-Live 4) with
  `data/dukascopy/scripts/mt5_ticks_export.py`, Algo Trading OFF. 2026-01-02 -> 2026-12-09, ~166 M ticks, median spread 9-13 points.
  Real bid AND real ask are used, so no simulated 8-11 point spread and no spread seeds (stress item 4 "spread re-draws" is N/A).
- MT5 tick time = **New York + 7 h** (UTC+2 winter, UTC+3 during US DST). Verified by matching minute closes with Dukascopy M1:
  median gap $0.28-0.34 at that offset vs $5-22 at other offsets (`vt_offset.py`). Converted with `lh_tick.ny7_shift`.
- Dukascopy ticks stay as the cross-check (download still running at the time of writing).
- Pool of 2 workers (PC has 7.8 GB RAM).
- Post-hoc only (not in the spec, labelled as such): `sess_gmt=True` runs the 03:00-21:00 window on GMT, as the EA does LIVE
  (see code finding above), to compare tester-vs-live sessions.
