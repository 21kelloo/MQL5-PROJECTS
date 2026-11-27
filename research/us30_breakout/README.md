# US30 range breakout with ATR offset ("vault break") — FAIL on every setup

Rules in [SPEC.md](SPEC.md) (committed before running). Code: `us30.py`. Data: Dukascopy US30 hourly BID/ASK,
2018-04 → 2026-10 (earlier years lack overnight hours). IS 2018-04 → 2022-06, OOS 2022-07 → 2026-10. Spread in every fill.
4 setups (London 08–11 or Asian 01–08 range × close 18:00 or 23:00 server) × 30 variants
(offset 0 / 0.1 / 0.25 / 0.5 / 1 × daily ATR14, stop opposite edge / 0.5 % / 1 %, OCO or not). All 120 in `results/all_variants.csv`.

## Verdict

| Setup | Chosen in-sample | IS PF / net R | OOS PF / net R | Result |
|---|---|---|---|---|
| London range, close 18:00 | offset 0, opposite edge, OCO | 1.11 / +60 | 0.99 / −7 | FAIL |
| London range, close 23:00 | offset 0, opposite edge, OCO | 1.13 / +88 | 0.99 / −5 | FAIL |
| Asian range, close 18:00 | nothing eligible | — | — | FAIL |
| Asian range, close 23:00 | nothing eligible | — | — | FAIL |

What the grid shows (same in both periods):
- **The ATR offset makes it worse, steadily.** OOS PF for London/18:00/opposite/OCO: offset 0 → 0.99, 0.1 → 0.80, 0.25 → 0.67,
  0.5 → 0.67. Entering further beyond the range catches the move after it is already stretched; on US30 these extensions
  tend to come back. 1 × ATR fills on only ~50 days in 4 years.
- **No OCO is worse everywhere** (e.g. London/18:00/opposite, offset 0: OOS PF 0.73, −331 R): on two-way days both orders lose.
- **The 0.5 % stop is the worst** (too tight for US30's hourly swings); the 1 % stop is close to break-even (OOS PF 0.93–1.06)
  but never clears the bar in-sample.
- Hourly-bar caveat: when the entry and the stop fall inside the same hour, the stop is counted (conservative), which hurts
  the tight stops most. One-minute data would be fairer to the 0.5 % stop, but not enough to turn PF 0.3–0.6 into a pass.

## Amendment 1 — take profit (0.5 / 1 / 1.5 / 2 / 3 R or none) — still FAIL
720 variants (`results_tp/all_variants.csv`). Chosen in-sample per setup:

| Setup | Chosen | IS PF / net R | OOS PF / net R | Result |
|---|---|---|---|---|
| London, close 18:00 | offset 0.5 ATR, opposite edge, OCO, TP 2R | 1.18 / +7 (258 trades) | 0.67 / −27 | FAIL |
| London, close 23:00 | offset 0, opposite edge, OCO, no TP | 1.13 / +88 | 0.99 / −5 | FAIL |
| Asian, close 18:00 | nothing eligible | — | — | FAIL |
| Asian, close 23:00 | offset 1 ATR, opposite edge, TP 0.5R | 1.21 / +4 (139 trades) | 0.52 / −16 | FAIL |

**Not one of the 720 variants has PF ≥ 1.10 in both periods.** The in-sample winners with a TP are small (+4 to +7 R on
140–260 trades) and reverse out-of-sample. A take profit does not rescue the breakout on US30.
