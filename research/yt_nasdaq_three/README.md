# Three Nasdaq strategies from YouTube — results (SPEC.md, pre-registered 2026-12-03)

MNQ one-minute data 2019-05 → 2026-11-18, $2 commission per micro round turn, 1 tick slippage on market and stop fills.
`yt3.py` runs the strategies, `portfolio.py` adds them to SAPSAN (Tickmill MT5 backtest, no Liquidity Hunter).

**Bug fixed before judging:** in version B the 14-session ATR was NaN for 14 days after every half-day session, so B skipped
~40 % of days. Fixed to use the last 14 completed full sessions, as SPEC.md says. Days with fewer than 300 regular-session
minutes (half-days) are not traded. Also fixed in `portfolio.py`: time under water was first computed on an already
cumulative curve (all zeros); recomputed on daily returns.

## Each strategy alone (R after costs)

| Strategy | Half | Trades | Win % | PF | Net R | Max DD R | Longest under water |
|---|---|---|---|---|---|---|---|
| A ORB5 paper (10R target) | 2019–22 | 914 | 24.6 | 1.13 | 95.8 | 37.8 | 386 d |
| | 2023–26 | 963 | 24.8 | **1.08** | 61.0 | 45.9 | 538 d (open 282 d) |
| B ORB5, stop 10 % ATR, hold to close | 2019–22 | 900 | 18.4 | 1.21 | 163.0 | 28.2 | 147 d |
| | 2023–26 | 963 | 18.0 | 1.16 | 131.1 | 49.0 | 354 d |
| C Noise band (Beat the Market) | 2019–22 | 513 | 38.8 | 1.27 | 150.4 | 31.4 | 168 d |
| | 2023–26 | 529 | 42.9 | 1.32 | 281.9 | 42.7 | 449 d |

- A **fails** (PF 1.08 in 2023–26). B and C **pass** the both-halves rule. None meets the 2-month recovery rule on its own.
- C: 1 R = $37.63 per contract (median entry-to-exit-level distance, 18.8 pts). C made 71 % of its net on its 10 best days.
- C differs from the video in trade count (1,042 here vs ~1,564 for 2020–26 there) and 2024 (−13.6 R here, positive there),
  most likely because exits here are only checked every 30 minutes (SPEC.md). The 9 Apr 2025 day replicates.

## Added to SAPSAN (Tickmill, 2020-01 → 2026-11-18, new strategy at SAPSAN base risk 0.156 % per R)

| Portfolio | Longest under water | Spells > 60 d | Max DD | CAGR | Sharpe |
|---|---|---|---|---|---|
| SAPSAN alone | 133 d | 5 | 12.1 % | 42.6 % | 2.48 |
| + A | 117 d | 7 | 11.6 % | 46.2 % | 2.38 |
| + B | 117 d | 7 | 9.9 % | 49.6 % | 2.40 |
| **+ C** | **119 d** | **5** | **10.4 %** | **55.8 %** | 2.46 |
| + B and C | 126 d | 8 | 10.1 % | 63.1 % | 2.32 |

Daily correlation with Vault Break: A 0.14, B 0.13, C 0.21; with SAPSAN: 0.13 / 0.14 / 0.10; B vs C 0.34.

**Verdict (SPEC rule: pass alone, and don't worsen the portfolio's longest time under water or its count of >60-day spells):**
only **C (noise band)** qualifies. B shortens the worst stretch but adds two more >60-day spells.
