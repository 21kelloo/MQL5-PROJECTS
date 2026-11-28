# SAPSAN intraday strategies on CME micro futures (MNQ + gold)

Rules in [SPEC.md](SPEC.md), committed before running; SAPSAN defaults, nothing tuned. Code: `sf.py` (engine), `strats.py`
(the six strategies), `run.py`, `analyze.py`. Data: Databento MNQ 1-minute 2019-05 → 2026-11, GC 2013–2019 + MGC 2020 → 2026-10
(bid/ask). Costs: $2 per micro contract round turn + 1 tick slippage on every market/stop fill. Everything is flat before the
CME close (NasMom closes at 15:55 CT; holiday early closes exit at the last bar).

![equity](results/equity_curves.png)
![drawdown](results/portfolio_drawdown.png)

## Each strategy (full data period, 1 R per trade after costs)

| Strategy | Period | Trades | Win % | PF | Net R | Avg R | Max DD R | Net/DD |
|---|---|---|---|---|---|---|---|---|
| Night ORB | 2019-06 → 2026-11 | 783 | 52.5 | **1.42** | +123.7 | +0.158 | 8.7 | 14.3 |
| NasMom (flat 15:55 CT) | 2019-05 → 2026-11 | 979 | 52.1 | 1.23 | +91.9 | +0.094 | 15.1 | 6.1 |
| Vault Break | 2019-06 → 2026-11 | 1,582 | 65.0 | 1.17 | +70.8 | +0.045 | 13.1 | 5.4 |
| CE50 | 2019-05 → 2026-11 | 1,939 | 33.8 | 1.13 | +149.2 | +0.077 | 35.0 | 4.3 |
| RangeNAS | 2019-05 → 2026-11 | 1,938 | 38.9 | 1.10 | +107.4 | +0.055 | 53.1 | 2.0 |
| Gold range (as coded) | 2013-01 → 2026-10 | 3,485 | 40.1 | 1.04 | +82.6 | +0.024 | 65.4 | 1.3 |
| Gold range, 1 % stop | 2013-01 → 2026-10 | 3,485 | 49.4 | 1.09 | +88.1 | +0.025 | 29.7 | 3.0 |

## Portfolio — $50,000 account, $250 base risk (SAPSAN multipliers: gold range and CE50 × 0.5), 2019-05 → 2026-10

| | Gold range as coded | Gold range 1 % stop |
|---|---|---|
| Trades | 9,054 | 9,054 |
| Net profit | **+$95,065** | +$96,015 |
| Max drawdown | $10,958 (22 % of the start) | $9,137 |
| Net / max DD | 8.7 | 10.5 |
| Profit factor (portfolio R) | 1.15 | 1.16 |
| Worst day | −$1,279 | −$1,288 |
| Sharpe (daily, annualised) | 1.28 | 1.30 |
| Longest time under water ($) | 666 days (2019-06 → 2021-04) | 419 days (2020-02 → 2021-04) |
| Positive months | 63 % of 90 (worst −$4,688, best +$10,097) | |

Per year ($, portfolio with gold range as coded): 2019 (from May) −3,093 · 2020 −2,855 · 2021 +18,117 · 2022 +16,363 ·
2023 +8,513 · 2024 +21,040 · 2025 +19,615 · 2026 (to Oct) +17,366. Per strategy and year: `results/usd_by_year.csv`, `results/R_by_year.csv`.

Daily correlation between strategies is low (−0.04 to 0.29; `results/daily_corr.csv`), which is why the portfolio is smoother than its parts.

## Caveats
- **Gold on micro contracts is too coarse at this risk.** The gold range gets $125 of risk (0.5 × $250); one MGC contract
  risks $10 per $1, so with gold above ~$2,500 most 1 %-stop trades risk more than 2 × $125 and are skipped (659 of 1,887 in
  the portfolio period; none taken in 2025–26). The $ results for gold are therefore not comparable with its R results.
  CE50 skips 195 wide-range days for the same reason.
- 2019–2020 lost money (RangeNAS −$7,287 in 2020); the portfolio needed until early 2021 to recover.
- MNQ has no bid/ask in our data: the 1-tick slippage stands in for the spread. Prop-firm commissions are often higher than $2.
- Prop futures accounts (e.g. a $50k account with a ~$2,000 trailing drawdown) could not carry this risk: the max drawdown
  here is about $11,000. At one micro contract per trade the risk cannot be cut much further.
- Back-adjusted continuous contracts; holiday early closes are handled by exiting at the last bar before the break.

## Topstep 50K Trading Combine simulation (`combine_sim.py`)
Rules (Topstep help centre, Nov 2026): target $3,000 (raised if one day > 55 % of it), $2,000 trailing end-of-day max loss
(locks at $50k), min 2 days, no daily loss limit chosen. A challenge starts on every trading day 2019-06 → 2026-06; portfolio
as coded. "Strict" counts each day's losing trades before its winners.

| Base risk | Pass % (strict / EOD) | Median days to pass | Expected tries | Tries for 90 % chance |
|---|---|---|---|---|
| $250 (curve above) | 36 / 42 | 20 | 2.8 | 6 |
| **$150** | **51 / 53** | 30 | **2.0** | **4** |
| $100 | 51 / 53 | 64 | 2.0 | 4 |
| 1 micro per trade | 41 / 44 | 21 | 2.4 | 5 |

Pass % by start year ($150, strict): 2019 14, 2020 20, 2021 70, 2022 68, 2023 55, 2024 56, 2025 57, 2026 52.
Attempts started in the same bad period fail together, so "expected tries" assumes average conditions.
