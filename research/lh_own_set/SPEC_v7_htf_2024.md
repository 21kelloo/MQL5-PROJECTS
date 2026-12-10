# Your LH design re-selected on 2024-25, tested on 2026 — fixed $ — pre-registered

Written **2026-12-10, before any run.** User's correction: SPEC_v4 selected on Jan-Jun 2026, so 2026 was never a clean
out-of-sample. Here the whole selection uses only **IS = 2024-06-11 -> 2025-12-31** (Vantage raw ticks; Vantage keeps no
earlier ticks) and **2026-01-01 -> 2026-12-08 is the untouched OOS**.

## Grid (same as SPEC_v4 incl. amendment 1)
Swing TF M15 / M30 / H1 x swing size 25 / 50 / 75 (strict extreme both sides) x max open 2 / 4 x RV switch
off / 0.9 / 1.0 / 1.1 / 1.25 (ADR5/ADR63, daily ranges from Dukascopy M1 2024-2026) = 90 combinations; pending orders live until
filled or replaced by a newer swing; SL 400, TP 10,000, trailing 50/20 on every tick, session 03:00-21:00 server, $6/lot.
Stage B on the Stage-A winner: SL squeeze to 200 / 150 / 100 / 60 / 40 after the fill (400 = none).

## Money: FIXED $100 per order at the 400-point stop (0.25 lot), no compounding. Results in $ and R (1R = $100).

## Selection (IS only)
Stage A: highest IS net $ with PF > 1.1 and >= 50 trades. Stage B: same rule over the squeeze values (400 included).
If nothing qualifies: verdict "no edge found in 2024-25".

## Reported
All 90 on IS and OOS; winner and squeeze table; spread floors 8/15/20/30/40/50 on the final choice (IS and OOS);
bootstrap P(net <= 0) and sign-flip on OOS; edge per trade; net after +20 points/trade.

## Verdict (fixed now)
"Design confirmed" if the final choice on OOS 2026: net > 0, PF > 1.3, edge >= 40 points/trade, net after +20 points/trade > 0,
bootstrap P(net <= 0) < 5 %, still positive at a 20-point spread floor.
