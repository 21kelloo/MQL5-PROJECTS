# Three Nasdaq strategies from YouTube — results (SPEC.md, pre-registered 2026-12-03)

MNQ one-minute data 2019-05 → 2026-11-18, $2 commission per micro round turn, 1 tick slippage on market and stop fills.
`yt3.py` runs the strategies, `portfolio.py` adds them to SAPSAN (Tickmill MT5 backtest, no Liquidity Hunter).

**Bug fixed before judging:** in version B the 14-session ATR was NaN for 14 days after every half-day session, so B skipped
~40 % of days. Fixed to use the last 14 completed full sessions, as SPEC.md says. Days with fewer than 300 regular-session
minutes (half-days) are not traded. **Same bug in C, found while plotting 2026 (after the first report):** a half-day blocked C
for the next 14 sessions (no trades in Jan 2026, almost none in July). Fixed to use the last 14 full sessions; the tables
below are the corrected run, and the first report's C numbers (and its "C qualifies" verdict) are withdrawn. Also fixed in `portfolio.py`: time under water was first computed on an already
cumulative curve (all zeros); recomputed on daily returns.

## Each strategy alone (R after costs)

| Strategy | Half | Trades | Win % | PF | Net R | Max DD R | Longest under water |
|---|---|---|---|---|---|---|---|
| A ORB5 paper (10R target) | 2019–22 | 914 | 24.6 | 1.13 | 95.8 | 37.8 | 386 d |
| | 2023–26 | 963 | 24.8 | **1.08** | 61.0 | 45.9 | 538 d (open 282 d) |
| B ORB5, stop 10 % ATR, hold to close | 2019–22 | 900 | 18.4 | 1.21 | 163.0 | 28.2 | 147 d |
| | 2023–26 | 963 | 18.0 | 1.16 | 131.1 | 49.0 | 354 d |
| C Noise band (Beat the Market) | 2019–22 | 882 | 38.1 | 1.20 | 208.1 | 47.7 | 250 d |
| | 2023–26 | 897 | 40.7 | 1.22 | 336.8 | 93.2 | 534 d |

- A **fails** (PF 1.08 in 2023–26). B and C **pass** the both-halves rule. None meets the 2-month recovery rule on its own.
- C: 1 R = $37.04 per contract (median entry-to-exit-level distance, 18.5 pts). C made 63 % of its net on its 10 best days.
- C now replicates the video: 1,620 trades 2020–26 (video ~1,564), every year 2020–26 positive, a rough January 2026,
  and the 9 Apr 2025 day (stopped at 10:00, long 12:30 to the close, +$3,646 on one micro).

## Added to SAPSAN (Tickmill, 2020-01 → 2026-11-18, new strategy at SAPSAN base risk 0.156 % per R)

| Portfolio | Longest under water | Spells > 60 d | Max DD | CAGR | Sharpe |
|---|---|---|---|---|---|
| SAPSAN alone | 133 d | 5 | 12.1 % | 42.6 % | 2.48 |
| + A | 117 d | 7 | 11.6 % | 46.2 % | 2.38 |
| + B | 117 d | 7 | 9.9 % | 49.6 % | 2.40 |
| + C | 142 d | 5 | 9.9 % | 59.5 % | 2.38 |
| + B and C | 142 d | 3 | 10.5 % | 66.8 % | 2.24 |

Daily correlation with Vault Break: A 0.14, B 0.13, C 0.25; with SAPSAN: 0.13 / 0.14 / 0.12; B vs C 0.40.

**Verdict (SPEC rule: pass alone, and don't worsen the portfolio's longest time under water or its count of >60-day spells):**
**none qualifies strictly.** B adds two >60-day spells; C and B+C lengthen the worst stretch from 133 to 142 days. B+C is the
closest: 9 days longer at worst, but >60-day spells fall from 5 to 3. Equity curves: `results/equity_curves.png` (`curves.py`).
