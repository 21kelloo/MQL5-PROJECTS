# Gold Session Breakout: Dukascopy XAUUSD bid/ask, 2008-01 .. 2026-10

Rules: `SPEC.md`, committed before any result (commit `71a8a77`). The one tie rule was added before the first run. Code: `gsb.py`.
Results:
- `results/`: 2020-01 .. 2026-10, the first test.
- `results_2008_2019/`: an unseen period, run after the first results with no changes.

The setup:
- Range from 03:05 to 06:05; stop orders at the range high and low from 06:05; one trade per day.
- Stop 1 % of entry. Exit at 18:55. No take-profit.
- Bias from H4 swing structure (higher highs and higher lows, or lower lows and lower highs); no trade on ranging days.
- 1 R = the 1 % stop, so at 1 % account risk, 1 R = 1 % of the account.

## Verdict
**The rule as written (with the H4 bias) has no edge:**

| Period | Clock | Trades | PF | R per year | Positive years |
|---|---|---|---|---|---|
| 2020–2026 | Server time | 805 | 1.10 | +3.1 | 4/7 |
| 2020–2026 | Fixed GMT+2 | 830 | 1.08 | +2.5 | 5/7 |
| 2008–2019 | Server time | 1,550 | 0.98 | −0.9 | 6/12 |
| 2008–2019 | Fixed GMT+2 | 1,612 | 1.00 | −0.1 | 6/12 |
| 2008–2026 | Server time | 2,355 | 1.02 | +0.6 | 10/19 |

It fails the pass mark set in advance in both periods.

**Without the bias (control run: both orders every day), the edge is real but small:**

| Period | Clock | Trades | PF | R per year | Positive years | Max DD (R) |
|---|---|---|---|---|---|---|
| 2020–2026 | Server time | 1,751 | 1.23 | +15.7 | 5/7 | 26.8 |
| 2020–2026 | Fixed GMT+2 | 1,756 | 1.19 | +13.8 | 6/7 | 20.1 |
| 2008–2019 | Server time | 3,077 | 1.05 | +3.7 | 7/12 | 35.9 |
| 2008–2019 | Fixed GMT+2 | 3,085 | 1.07 | +4.9 | 8/12 | 51.6 |
| 2008–2026 | Server time | 4,828 | 1.11 | +8.1 | 12/19 | 35.9 |

- On the unseen 2008–2019 data the profit factor falls from about 1.2 to about 1.05. Most of the profit comes from a few strong gold years: 2013, 2016 and 2020–2026.
- The worst drawdown is about 36 R, which is 36 % of the account at 1 % risk. That is too deep for a prop account.

## Correlation with the SAPSAN gold strategies (2020–2026, daily R by close date, server time)

| | SD | GS | RG | DC | AC | SAPSAN gold sleeve | BrightFunded portfolio |
|---|---|---|---|---|---|---|---|
| No bias, daily | 0.05 | 0.09 | **0.57** | 0.12 | 0.09 | 0.38 | 0.26 |
| No bias, monthly | 0.09 | 0.15 | **0.56** | 0.17 | 0.16 | 0.37 | 0.32 |
| With bias, daily | 0.05 | 0.11 | 0.30 | 0.08 | 0.11 | 0.26 | 0.15 |

- It is largely a copy of RG (Range6J Gold).
- RG builds its range at 01:40–06:40 server time and closes at 19:00; this strategy uses 03:05–06:05 and exits at 18:55.
- RG trades on 99.5 % of this strategy's trading days, in the same direction on 87 % of them.

Effect of adding the no-bias version to the BrightFunded portfolio, 2020–2026:

| Weight | R per year | Max DD (R) | Worst month (R) | Sharpe |
|---|---|---|---|---|
| 0 (current) | 123.1 | 35.7 | −16.7 | 2.70 |
| 0.5 | 131.0 | 35.9 | −18.0 | 2.75 |
| 1.0 | 138.8 | 36.2 | −19.4 | 2.75 |

The extra return comes from the strong 2020–2026 period. Before 2020 the edge was about a quarter as large, and the extra risk sits on the same days as RG.

## Limits
- Bias swings are Williams fractals (2 bars each side) on H4. The trader's own swing definition might differ.
- High-impact news is not filtered, as the template says.
