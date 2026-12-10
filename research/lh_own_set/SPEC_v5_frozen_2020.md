# Your LH design, FROZEN, on Vantage ticks 2020-2026 with FIXED $ risk — pre-registered

Written **2026-12-10, before any 2020-2025 tick was exported or run.** Settings frozen from SPEC_v4 (selected there on
Jan-Jun 2026, nothing re-tuned): **M15 swings, 50 bars left = right (strict extreme), max 2 open / 2 pending, no RV switch,
pending orders live until filled or replaced by a newer swing, SL 400 points squeezed to 200 on the first tick after the
fill, TP 10,000, trailing 50/20 on every tick, session 03:00-21:00 server, stop orders exactly at the swing, $6/lot.**

## Data
Vantage raw XAUUSD+ ticks exported read-only from the user's MT5 (2020-01 -> 2026-12-08), server time NY+7 converted to UTC
(lh_tick.ny7_shift). Months that Vantage cannot supply are listed, never filled.
**IS = 2020-01-01 -> 2023-12-31. OOS = 2024-01-01 -> 2026-12-08** (user's split). Nothing is selected on IS: the design is
already fixed, so IS and OOS are two independent checks.

## Money (user's request): FIXED $ per trade, no compounding
Every order risks **$100 at the 400-point stop** (= 0.25 lot, on a $10,000 reference), whatever the balance.
After the squeeze to 200 the money at risk is $50. Results in $, R (1R = $100) and % of $10,000 (simple, not compounded).
Reference: your old M1 set (lookback 50, max 7, 23 h expiry, no squeeze) with the same fixed $100.

## Reported
Per year and per half: trades, win %, net $ / R, PF, edge per trade (points), net after +10 / +20 points cost per trade,
max drawdown $ and % of $10k, longest time without a new equity high, worst month, % months positive, bootstrap
(10,000) chance of a non-positive result, sign-flip luck test.

## Verdict (fixed now)
"The design holds" if on OOS 2024-2026: net > 0, PF > 1.3, edge >= 40 points/trade, net after +20 points/trade > 0,
bootstrap P(net <= 0) < 5 %; AND on IS 2020-2023: net > 0 and PF > 1.1.

## Amendment 1 (2026-12-10, before any run) — what Vantage can supply
Vantage's server keeps XAUUSD+ ticks only from **2024-06-11** (requests for earlier dates return June 2024). Therefore:
- **OOS 2024-06-11 -> 2026-12-08 on Vantage raw ticks** (main). The part 2024-06-11 -> 2025-12-31 has never been seen by
  the design in any form, so it is reported separately as the cleanest test.
- **IS 2020-01-01 -> 2023-12-31 on Dukascopy ticks** (real ask), downloaded now (~18 h). Because the feed differs, the OOS is
  also run on Dukascopy ticks 2024-2026 so IS and OOS can be compared on one feed.
Verdict rule unchanged, applied to Vantage OOS; the IS condition is applied on Dukascopy.
