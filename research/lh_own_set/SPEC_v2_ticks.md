# Liquidity Hunter own set — TICK test 2026, in-sample / out-of-sample, two new entry/exit ideas — pre-registered

Written **2026-12-09, before any tick result was seen** (tick data still downloading). Builds on SPEC.md (settings unchanged).
Why: the user ran this set on a raw-spread account; it worked Jan-Mar 2026 and bled from April. The M1-candle test said
April-October kept rising, so the candles may be hiding what happens inside each minute. Ticks settle that.

## Data
Dukascopy XAUUSD ticks (bid + ask), 2026-01-01 -> 2026-12-08, downloaded on this PC with data/dukascopy/scripts/duka_ticks.py.
M1 bid bars for swing detection are built from the same ticks. Missing hours are listed, never filled.
- **In-sample (IS): 2026-01-01 -> 2026-03-31. Out-of-sample (OOS): 2026-04-01 -> 2026-12-08.** Each starts a fresh $10,000;
  a continuous Jan -> Dec run is also reported.

## Base strategy = SPEC.md, unchanged
Lookback 50/50 M1, stop orders at the swing, session 03:00-21:00 server time (NY+7), pending kept outside the session, max 7
positions / 7 pending, SL 400 / TP 10,000 points, trailing start 50 / distance 20 points on every tick, London off, 5% risk
compounding (lot from balance x 5% / 400 points), 23 h expiry, duplicate guard 1 point, wrong-side orders rejected, $6/lot RT.
- Spread (main): Dukascopy BID ticks + simulated 8-11 points (redrawn each minute), as SPEC.md. Stress: Dukascopy's own tick ask.
- Fills on ticks: a stop order fills at the first tick that reaches it, at THAT tick's price (so gaps/jumps give real slippage);
  SL/TP/trailing exits likewise at the first tick through the level, at that tick's price.

## Idea 1 — early entry (as SAPSAN's Liquidity Hunter: offset in % of price)
Buy stop at swing_high x (1 - off), sell stop at swing_low x (1 + off), i.e. BEFORE the level.
off in {0 (baseline), 0.005, 0.01, 0.02, 0.05, 0.10, 0.14 (SAPSAN default)} %. (At $4,000: 0 / 20 / 40 / 80 / 200 / 400 / 560 points.)
Orders still on the wrong side of the market at placement are rejected (as the broker would).

## Idea 2 — SL squeeze right after the fill
The order is sent with SL 400 points (lot still sized on 400 points, so the money at risk becomes 5% x S/400).
On the first tick after the fill (+ latency, below) the SL is moved to S points from the entry:
S in {400 (baseline = no squeeze), 200, 150, 100, 60, 40}. If that tick is already beyond the new SL, the position is closed
at that tick (what the EA would have to do). Trailing (50/20) then works on top as before; TP unchanged.
Latency: 0 (next tick) in all main runs; stress 500 ms and 2 s for the IS-selected combination.

## Grid and selection (fixed now)
7 offsets x 6 SL values = 42 combinations, all run on IS and OOS.
- **Selection on IS only:** the combination with the highest IS net return among those with IS profit factor > 1.1 and >= 100 trades.
- Reported OOS: the IS-selected combination, the baseline (0 / 400), and the whole 42-combination OOS distribution.

## Runs
1. Baseline on ticks, Jan-Oct 30: compare with the M1-candle result (same months) -> did the candles hide the bleeding?
2. Baseline IS and OOS; month-by-month 2026; exit-type mix; average win/loss in points; slippage on fills measured from ticks.
3. 42-combination grid, IS and OOS (idea 1 alone = SL 400 row; idea 2 alone = offset 0 column; combined = the rest).
4. IS-selected combination: latency 500 ms / 2 s; Dukascopy-ask stress; spread re-draws (5 seeds).
5. Bootstraps (trades 10,000, days 10,000) and order shuffles on OOS for baseline and the selected combination.
6. If the user supplies the MT5 history from April: trade-by-trade match of real fills vs tick simulation.

## Verdict rules (fixed now)
- "Baseline still works" = OOS net positive after $6, PF > 1.1, median OOS day-bootstrap positive.
- "New idea wins" = the IS-selected combination is OOS positive after $6, PF > 1.1, beats the baseline's OOS net return,
  median OOS day-bootstrap positive, and stays positive at 500 ms latency.
