# RangeDE40 rules on NAS100 (US100): rules fixed before running

Claim to test (from the user's MT5 tests): SAPSAN's GER40 range breakout works on NAS100 with unchanged settings.

- **Rules:** SAPSAN 1.20 RangeDE40 with its defaults, unchanged.
  - Range = 08:00–11:00 server (New York + 7 h).
  - At 11:00: a buy stop at the range high and a sell stop at the range low. The stop is the other side of the range.
  - No target. Close everything at 18:00 server.
  - Market entry if price is already beyond a side; OCO (corrected 2026-11-15). Monday to Friday.
- **Code:** `research/sapsan_bidask/code/others.run_rangede40`, the same function as the GER40 tests, run on Dukascopy
  US100 M1 BID+ASK, 2013-05 .. 2026-11-13. The real spread is paid; no commission.
- **Pass mark** (as for every strategy before it): profit factor ≥ 1.10 and net R > 0 in both 2013-05..2019 and
  2020..2026-11.
- **Also reported:**
  - the same strategy on GER40, for comparison;
  - daily correlation with SAPSAN's Nasdaq strategies (VB, NO, NM, IBS US100) and with the whole SAPSAN 1.20 + LH 2.5X;
  - its effect on that portfolio at weight 1 (R/yr, max drawdown, −5R days).
