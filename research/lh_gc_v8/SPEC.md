# SPEC v8: frozen v7 LH design on GC futures, 2020-2026 (written 2026-12-10, before any run)

**Design (frozen from v7, no re-tuning):**
- M30 swings, 25 bars each side, max 2 open.
- RV = ADR5/ADR63 must be at least 0.9, measured on GC's own daily ranges.
- No SL squeeze, no order expiry: a new swing replaces the pending order.
- SL 400 pts ($4.00), trail starts at 50 pts and trails 20 pts behind, session 03:00-21:00 server time (NY+7).

**Data:**
- Databento GLBX.MDP3 GC.v.0 1-minute trade bars, ratio back-adjusted at each roll. The roll ratio is GC.v.1 / GC.v.0 at the last common minute.
- Bid/ask comes from the front contract's bbo-1m; the spread is at least 1 tick ($0.10 = 10 pts).

**Price path inside a bar (candle limitation):** each minute is replayed as 4 bid ticks: open, then the nearer of high/low, then the other, then close. Ask = bid + spread.

**Calibration (decides whether the GC numbers can be trusted):** the same bar-path engine runs on Vantage XAUUSD+ M1 bars built from the real ticks, Jun 2024 - Dec 2026. It is compared with the real-tick v7 result for the same windows.
- If the bar-path net is within ±35% of the tick net in both windows, the method is accepted.
- Otherwise the GC results are reported as indicative only.

**Sizing and costs:**
- Fixed $100 risk per trade (0.25 lot of 100 oz; real-world equivalent is about 2-3 MGC).
- Commission $5 per 100 oz round trip.
- Stress: +10 and +20 pts extra spread.

**Split:** IS 2020-01-01 .. 2023-12-31, OOS 2024-01-01 .. 2026-12-09. The rule is frozen, so IS is a check, not a selection.

**Pass (OOS):** net > 0, PF > 1.3, edge ≥ 40 pts/trade, still net > 0 at +20 pts, bootstrap P(sum ≤ 0) < 0.05, IS also net > 0.

## Amendment 1 (2026-12-10, after the first calibration run, before any re-read of GC results)
The first run failed calibration: bar path −$2,637 IS and −$6,063 OOS, against +$1,141 and +$1,889 on ticks, with the same trades.
- **Cause:** a method bug. Fills happened at the next path point, often the bar's extreme: mean entry slippage was 541 pts, against about 10 on ticks.
- **Fix:** standard bar-test convention. Stop entries, SL, trailing stops and TP fill at their level unless the path gapped through it.
- Design, split and pass bar are unchanged. The first-run results are kept in `results_run1/`.
