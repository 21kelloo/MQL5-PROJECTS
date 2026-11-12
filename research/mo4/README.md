# MO4 (SMA-20 trend EA, H4): Dukascopy bid/ask, 2020-01 .. 2026-10

Rules: `SPEC.md`, committed before any result (commit `c8c606a`) and not changed afterwards. Code: `mo4.py`.
Results:
- `results/summary.csv`: 21 runs, with net R per year.
- `results/trades.csv.gz`: every trade.

The test: every new H4 bar, while flat, trade the side of the H4 SMA(20). Stop 100, 200 or 400 points; take-profit 3 × the stop;
a trailing stop 200 points behind once in profit; exit after 2 hours at the latest; 1 % daily loss limit. 7 markets.

## Verdict: loses in every market and every year
All 21 runs lose, and none has a single positive year (0 of 7 in every run).

| Market | PF (stop 100 / 200 / 400 points) | R per year (stop 400) | Win % (stop 400) |
|---|---|---|---|
| XAUUSD | 0.08 / 0.32 / 0.44 | −171.9 | 29.5 |
| EURUSD | 0.61 / 0.73 / 0.75 | −47.6 | 41.2 |
| GBPUSD | 0.36 / 0.60 / 0.68 | −75.9 | 38.0 |
| USDJPY | 0.42 / 0.66 / 0.72 | −63.5 | 38.9 |
| US100 | 0.64 / 0.72 / 0.76 | −70.1 | 37.2 |
| GER40 | 0.35 / 0.58 / 0.65 | −105.6 | 35.1 |
| US500 | 0.90 / 0.89 / 0.89 | −16.9 | 45.4 |

The document claims a 40 % win rate and PF 1.81. The win rates here are similar (29–45 % with the 400-point stop), but no run comes near that profit factor.

## Why
- **The 2-hour limit decides most trades.** On forex and US500, 63–81 % of trades end on time. The take-profit at 3 × the stop is almost never reached (0–3.5 % of trades with the 200- and 400-point stops).
- **No edge before costs.** For EURUSD with a 400-point stop the average trade is about −0.007 R before costs and −0.032 R after them.
  Over 2 hours, which side of a 20-bar H4 average price is on says nothing about the next move.
- **The "momentum confirmation" (Ask > Bid) is always true**, so it filters nothing.
- **Small stops are worse.** On gold a 100-point ($1) stop is about 2.5 spreads, so 94 % of trades stop out.

## Limits
- The EA's real stop distance and entry timing are not in the document. A grid of 100, 200 and 400 points was used,
  with entry at each new H4 bar (SPEC.md).
- A different point size or stop would change the details, but not the lack of edge before costs.
