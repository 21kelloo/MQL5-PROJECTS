# "CE 50 % model" on NQ: Dukascopy US100 bid/ask, 2013-05 .. 2026-10

Rules: `SPEC.md`, committed before any result (commit `ec44818`) and not changed afterwards. Code: `ce50.py`.
Results:
- `results/summary.csv`: per variant and period, with R per year.
- `results/trades.csv.gz`: every trade.
- `results/trades_MAIN_midprice.csv.gz`: the cost check below.

The setup: the 8:30–9:30 ET range; the first 3-minute candle after 9:30 closes above or below the 50 % midpoint, giving a buy or a sell; the stop is the other side of the range,
trailed to 15-minute swings; exit at 16:00 ET. 1 R = the distance from entry to the initial stop.

## Result as fixed (Dukascopy CFD spread)
| Variant | Period | Trades | Win % | PF | R per year | Max DD (R) | Positive years | Largest win |
|---|---|---|---|---|---|---|---|---|
| MAIN (3-bar swing trail) | 2021–2026 | 1,501 | 34.2 | 1.18 | +26.4 | 27.4 | 5/6 | 11.6 R |
| MAIN | 2013–2020 | 1,912 | 29.7 | 1.00 | 0.0 | 117.7 | 4/8 | 20.5 R |
| W2 (5-bar swing trail) | 2021–2026 | 1,501 | 32.9 | 1.17 | +26.5 | 25.7 | 6/6 | 18.8 R |
| W2 | 2013–2020 | 1,912 | 28.0 | 1.02 | +4.2 | 92.1 | 4/8 | 20.5 R |
| FIXED (no trail) | 2021–2026 | 1,501 | 32.0 | 1.16 | +27.3 | 31.4 | 6/6 | 18.8 R |
| FIXED | 2013–2020 | 1,912 | 25.2 | 1.00 | −0.6 | 107.1 | 3/8 | 21.6 R |

**It fails the pass mark set in advance.** The reel's own period (2021–2026) holds up with all three stop rules, but
2013–2020 is break-even with deep drawdowns.

## Why 2013–2020 fails: the cost relative to the range
- **The range was small then.** The median risk (range edge to entry) was about 6–10 index points in 2013–2017 and 18 in 2018–2019, against 40–90 points since 2021.
- **The CFD spread ate the edge.** Dukascopy's US100 spread was 1–3 points, about 0.1–0.2 R per trade then and about 0.02–0.04 R now (around 1.4 points at 09:33).

Check added **after** seeing the results (MAIN variant, re-run on mid prices):

| Period | No cost | NQ-futures-like cost, 0.75 pt per round trip |
|---|---|---|
| 2021–2026 | PF 1.24, +34.7 R/yr | PF 1.21, +30.5 R/yr |
| 2013–2020 | PF 1.26, +39.9 R/yr | PF 1.11, +18.6 R/yr |

- **Before costs, the pattern is just as strong in 2013–2020 as in 2021–2026.**
- **With futures-like costs it would pass in both periods.** But that cost level was chosen after seeing the results, and stop slippage on NQ is not modelled.
- **At today's index level the range is large**, so a CFD spread of 1–2 points costs only a few hundredths of an R.

## Correlation with SAPSAN, 2021–2026, MAIN variant
| | NO | NM | VB | IB (US100) | BrightFunded portfolio |
|---|---|---|---|---|---|
| Daily | 0.29 | 0.16 | 0.15 | 0.03 | 0.14 |
| Monthly | 0.21 | 0.41 | 0.14 | 0.21 | 0.28 |

## Limits
- The source is a reel. "Each 15-minute swing" was coded as a fractal swing; a different swing definition could change the trailing exits.
- These are CFD prices, not NQ futures. Futures fills, fees and stop slippage would differ.
- One trade per weekday. Weekdays with data include some US holidays, when the CFD traded.

## Standalone EA
`EAs_2026/CE50_NQ.mq5` (v1.00) trades these rules on USTEC/NAS100. It reads M1 and M15 bars itself, so any chart
timeframe works. It uses the same clock, risk, panel and drawing code as `NasMomentum_5m.mq5`.

**Differences from this test:**
- The range, signal candle and swings use the chart's BID bars, where this test used mid prices. That shifts the
  midpoint by half the spread, which is a fraction of a point.
- On early-close days the trade stays open until the next session's first tick, where this test closed at the last bar.

**How to check it:**
1. Backtest on Vantage USTEC with "Every tick based on real ticks", 2021–2026.
2. The test above gives roughly a 34 % win rate, PF about 1.18 and about +26 R a year. The Journal prints `RESULT CE 50% model` with the EA's own R statistics.
3. Then run it forward on demo (see the conditions in the main conversation: 1–2 months, about 30–40 trades).

## Follow-up: long vs short, fixed targets, breakeven (Nov 2026)
**Long vs short.** MAIN trades by direction; split only, no rule change.

| Period | Side | Trades | PF with Dukascopy spread | PF at mid price, no cost |
|---|---|---|---|---|
| 2021–2026 | Long | 763 | 1.28 | 1.33 |
| 2021–2026 | Short | 738 | 1.09 | 1.15 |
| 2013–2020 | Long | 995 | 1.02 | 1.33 |
| 2013–2020 | Short | 917 | 0.97 | 1.20 |

Shorts have a smaller edge than longs, and it is uneven by year (2021–2026: −3.6, +5.5, −17.6, +24.1, +31.7, −1.9 R).

**Targets and breakeven.** Rules: `SPEC_targets.md` (commit `3e1ac76`, fixed before running). Code: `ce50_targets.py`.
Results: `results/targets_summary.csv` and `results/targets_trades.csv.gz`.

| Variant | 2021–2026 PF | 2021–2026 net R | 2013–2020 PF | 2013–2020 net R |
|---|---|---|---|---|
| MAIN (no target) | 1.183 | +153.8 | 1.000 | −0.3 |
| Breakeven at +1 R | 1.228 | +153.7 | 1.018 | +17.5 |
| Target 1 R | 1.053 | +35.9 | 0.815 | −184.0 |
| Target 2 R | 1.100 | +80.1 | 0.903 | −110.1 |
| Target 2 R + breakeven | 1.142 | +96.1 | 0.901 | −98.5 |
| Target 3 R | 1.148 | +122.8 | 0.923 | −90.1 |
| Target 5 R | 1.195 | +163.1 | 0.956 | −52.2 |

**Maximum favourable excursion of MAIN trades:**
- 21 % of losing trades had first reached +1 R, and 6 % had reached +2 R.
- Of all trades, 44 % reach +1 R, 25 % +2 R, 14 % +3 R and 6 % +5 R.

**Verdict:**
- **No variant passes** (better profit factor and net R in both periods).
- **Every fixed target lowers net R in 2013–2020,** and every target except 5 R also lowers it in 2021–2026.
  The profit comes from the few trades that run far, and a target cuts them off.
- **Breakeven at +1 R is about neutral on return:** the same net R in 2021–2026, +18 R in 2013–2020. It slightly
  lowers drawdown (27.4 → 26.3 R and 117.7 → 106.6 R). It is a matter of taste, not an edge.
