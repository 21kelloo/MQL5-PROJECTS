# LHD optimisation (user's request 2026-11-21, after the first LHD result): rules fixed before running

Same order logic as SPEC.md (prev-day H/L +/- 10 points, no OCO, two order modes: as coded / daily refresh),
on USTEC (Dukascopy USA100, 2013-06..) and XAUUSD (Dukascopy, 2008..), bid/ask, server time NY+7, results in R.

## Grid (per symbol)
- Stop distance, set when the order is placed: ATR(14, D1, last closed day) x {0.25, 0.5, 0.75, 1.0, 1.5},
  or % of price x {0.1, 0.2, 0.3, 0.5, 1.0}.
- Exit: fixed TP at RR {0.5, 1.0, 1.5, 2.0, 2.5, 3.0}; or the same TP + trailing stop; or trailing only (no TP).
  Trailing: starts once price is 1 R in profit, trails at 1 R (stop distance) behind the best BID (long) / ASK
  (short) of earlier bars (a bar's own high/low moves the stop only from the next bar: no intrabar look-ahead).
- Order mode: as coded / daily refresh.
- 10 stops x (6 + 6 + 1) exits x 2 modes = 260 versions per symbol.

## Selection and test (no peeking)
- In-sample = start..2019-12-31, out-of-sample = 2020-01-01..end. Only in-sample numbers are used to choose.
- Eligible: >= 300 in-sample trades. Score = in-sample net R / in-sample max DD R.
- Chosen = the eligible version with the best score whose neighbours (same stop type, stop one step either side,
  same exit and mode) both have in-sample PF >= 1.0 (plateau, not a spike).
- The chosen version is run once on 2020..end. Pass: OOS PF >= 1.10 and OOS net R > 0.
- Also reported: how many of the 20 best in-sample versions are profitable out-of-sample.
