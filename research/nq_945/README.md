# 9:45 New York one-direction test (Instagram reel), Dukascopy US100 bid/ask 2020–2026

Rules: `SPEC.md`, committed before the run (commit `c9f7e5b`) and not changed after. Code: `nq945.py`. Results:
`results/summary.csv` (one row per variant, with net R per year), `results/trades.csv.gz` (every trade),
`results/streaks_18.csv`.

1,755 trading days, 2020-01-03 .. 2026-10-30, one trade a day. The cost is the real Dukascopy spread at every tick.

## Verdict: no edge found
None of the three candidate lines passes the pass mark set in advance (beat the always-long control, positive in most stop/target pairs and most years).

| Line | Pairs positive (of 9) | Best R/yr | Worst R/yr |
|---|---|---|---|
| ORM: above or below the midpoint of the 09:30–09:44 range | 3 | +8.0 | −32.1 |
| VWAP: above or below session VWAP | 3 | +10.1 | −35.2 |
| PDC: above or below the previous close | 0 | −5.4 | −25.4 |
| Control: always long | 2 | +5.0 | −25.3 |

### The reel's own size: stop 0.10 % (about 29 points at today's 29,000)
Every version loses money and is negative in at least 5 of the 7 years.

| Line | Target | Win % | PF | R/yr | Positive years |
|---|---|---|---|---|---|
| ORM | 1× stop | 46.3 | 0.86 | −19.8 | 2/7 |
| VWAP | 1× stop | 45.7 | 0.84 | −23.1 | 2/7 |
| PDC | 1× stop | 46.6 | 0.86 | −18.8 | 1/7 |
| Always long | 1× stop | 45.3 | 0.82 | −25.2 | 1/7 |

- A 0.5× target gives a 57–60 % win rate and still loses: PF 0.68–0.75.
- At 0.10 % of 29,000, one R is about 29 points, roughly $58 a contract on MNQ.

### Wide stop, 2× target
- With a 0.30 % stop and a 0.60 % target, ORM makes +8.0 R/yr and VWAP +10.1 R/yr, each positive in 4–5 of 7 years.
  The always-long control with the same stop and target makes +2.7 R/yr. With a 0.20 % stop it makes +5.0 R/yr.
- Most of that profit comes from strong trend days in a rising Nasdaq, not from the line.
- Both lose about 31–36 R in 2020, and the result rests on 2–3 good years.
- This is one corner of the grid, picked with hindsight, so it does not count as a pass.

### 15 wins in 18 trades happens by luck
In the 1:1 versions, 0–1.1 % of all 18-trade windows have 15 or more wins. That includes versions that lose 19–23 R a year:
VWAP with a 0.10 % stop loses 23 R a year and still had one run of **17 wins out of 18**. Among thousands of people
posting a system like this, some will show a run like the reel's while the system loses money.

## Limits
- The real "line" is not known. Three common candidates were tested, and other definitions could behave differently.
- These are Dukascopy CFD prices, not CME futures. The spread at 09:45 is about 1.4 points. MNQ's 0.25-point spread
  plus fees is about 0.5–1 point, so these costs are similar or slightly higher.
- When one minute bar touches both the stop and the target, it counts as a stop (pessimistic).
