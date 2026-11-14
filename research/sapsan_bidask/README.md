# SAPSAN on genuine Dukascopy BID + ASK data

All SAPSAN strategies were re-run with the same rules as before, but on Dukascopy BID and ASK candles instead of
broker (Vantage/Tickmill) data. No rule or parameter was changed after seeing these results.

- **Main test:** M1 BID+ASK, 2020-01-02 .. 2026-10-30. Every simulated tick uses the spread measured at that moment:
  longs enter at the ask and exit at the bid, shorts the reverse.
- **Long check:** H1 BID+ASK from the start of Dukascopy history, for the strategies whose rules work on hourly bars
  (SD, GS, AC on gold from 2003, RB on GER40 from 2013).
- **Costs on top of the spread:**
  - Commission per round trip: XAUUSD 0.07, USDJPY 0.007 (price units).
  - Overnight financing: 0.008 % of price per night held.
- **Clock:** server time is New York + 7 h, the same as Vantage.
- **Data:** `data/dukascopy/` in this repo.

## Results, M1 BID+ASK, 2020-01 .. 2026-10 (R = multiples of risk per trade)

| Strategy | Market | Trades | PF | R/yr | Max DD (R) | 2024 | 2025 | 2026 (Jan–Oct) |
|---|---|---|---|---|---|---|---|---|
| RJ (window A) | USDJPY | 1757 | 1.32 | 34.5 | 19.5 | 38.7 | 40.6 | 16.2 |
| AC | XAUUSD | 867 | 1.29 | 31.8 | 39.2 | 14.3 | 24.5 | 57.9 |
| NO | US100 | 729 | 1.43 | 17.6 | 10.3 | 21.5 | 11.4 | 19.8 |
| NM | US100 | 908 | 1.27 | 17.6 | 16.0 | 15.5 | 42.8 | 9.7 |
| RG (window A) | XAUUSD | 1786 | 1.12 | 16.3 | 34.5 | 27.9 | 2.4 | 37.5 |
| RB | GER40 | 1713 | 1.17 | 14.4 | 22.2 | 30.7 | 31.3 | −5.9 |
| GS | XAUUSD | 1039 | 1.17 | 12.0 | 27.2 | 21.8 | 16.1 | 3.5 |
| VB | US100 | 1509 | 1.12 | 7.1 | 12.3 | −0.7 | 18.8 | 3.7 |
| DC | XAUUSD | 222 | 1.36 | 5.0 | 8.4 | 11.4 | 3.4 | 1.4 |
| SD (SmashDay) | XAUUSD | 1058 | 1.04 | 4.0 | 40.4 | 5.7 | 18.2 | 28.9 |
| IB | US500 | 144 | 1.63 | 2.1 | 2.4 | 5.7 | 2.1 | 0.4 |
| IB | US100 | 140 | 1.51 | 1.7 | 2.2 | 2.2 | 3.3 | −0.3 |

### Range window A vs B
| Strategy | Window | R/yr | Max DD (R) |
|---|---|---|---|
| RJ | A | 34.5 | 19.5 |
| RJ | B | 34.6 | 24.9 |
| RG | A | 16.3 | 34.5 |
| RG | B | 16.2 | 48.9 |

Window A has the same return with a smaller drawdown, so it is used in the portfolio below.

### Long-history H1 check (BID+ASK)
| Strategy | History | Trades | PF | R/yr |
|---|---|---|---|---|
| SD | 2003–2026 | 3471 | 0.91 | −7.6 |
| GS | 2003–2026 | 3533 | 1.02 | +1.6 |
| AC | 2003–2026 | 2786 | 1.14 | +14.4 |
| RB | 2013–2026 | 3265 | 1.12 | +11.0 |

- SmashDay is positive only in 2024, 2025 and 2026, and negative in most years before.
- GoldSpring is close to break-even before 2019.

### Same strategies, 2020-01 .. 2023-08: earlier single-price runs vs Dukascopy bid/ask
See `results/vs_single.csv`.
- Most strategies hold up: RJ 35.8 → 34.4 R/yr, NO 15.4 → 16.3, RB 6.6 → 11.2, AC 26.6 → 24.5.
- RG falls from 17.7 to 9.5 R/yr and GS from 11.0 to 5.4. Both are gold intraday strategies that are sensitive to the real spread.

### Portfolio (EA weights, daily R by close date)
Weights: RJ 1, RG 0.5, AC 0.5, DC 1, GS 0.5, SD 0.5 (Vantage) or 0 (BrightFunded), IB 1.5 each, NO 1, VB 1, RB 1, NM 0.5.

| | Vantage (SD 0.5) | BrightFunded (SD off) |
|---|---|---|
| R/yr | 125.1 | 123.1 |
| Max DD (R) | 35.5 | 35.7 |
| MC 95 % DD (R) | 53.9 | 49.0 |
| Worst day (R) | −6.6 | −6.5 |
| Worst month (R) | −18.4 | −16.7 |
| Positive months | 78 % | 72 % |
| Prop pass @ 0.5 % risk | 94 % (median 42 days) | 96 % (median 43 days) |
| Prop pass @ 0.25 % risk | 100 % (median 97 days) | 100 % (median 98 days) |

**Prop rule used:** target +10 %, max loss −10 %, daily limit −5 %, closed trades only (floating drawdown is not modelled), one start every 7 days.

**Drawdown at 0.5 % risk:** a 35.5 R drawdown equals −17.8 %, beyond a 10 % max-loss limit once funded. At 0.25 % risk it is −8.9 %.

## Files
| Path | Content |
|---|---|
| `code/` | simulation and summary scripts |
| `results/per_strategy.csv` | per-strategy metrics |
| `results/per_year.csv` | net R per strategy per year |
| `results/vs_single.csv` | single-price vs bid/ask comparison |
| `results/portfolio.csv` | portfolio metrics |
| `results/trades_*.csv` | every trade |

### Paths to edit before running
The scripts use absolute paths from the research machine. Change these to your own folders:
- `DUKA` in `ba_sims.py`
- `SC` in `gold4.py`
- `OUT` in `run_sapsan_ba.py`
- `R` and `OLD` in `summarize_ba.py`

`OLD` points to the earlier single-price trade file, which is not in this repo.

## Longer history: October 2013 .. October 2026 (M1 BID+ASK)
Gold and USDJPY M1 were extended back to 2008 and 2013, and US100, US500 and GER40 back to their first usable
Dukascopy data (2013-05-22, and GER40 2013-09-30). The portfolio starts in October 2013, when every strategy has data.
The rules are unchanged. From March 2020 on, every strategy except IB reproduces the 2020 run trade for trade. IB's
filter depends on how much history it has, so it takes a few more trades in the longer run.
Trades: `results_2013/`.

| | Vantage (SD 0.5) | BrightFunded (SD off) |
|---|---|---|
| Total R | 994.9 | 1017.9 |
| R/yr | 76.1 | 77.8 |
| Max DD (R) | 52.8 (Mar 2016 → Feb 2017) | 42.4 (Mar 2016 → Feb 2017) |
| MC 95 % DD (R) | 81.5 | 73.0 |
| Worst day / month (R) | −7.5 / −25.2 | −7.0 / −24.4 |
| Days of −5 R or worse | 27 | 19 |
| FTMO limits breached within a year (5 % daily, 10 % max), at 0.25 / 0.5 / 0.75 / 1 % risk | 3 / 24 / 45 / 91 % | 0 / 18 / 37 / 89 % |

FTMO breach rates count closed trades only, from weekly start dates.

**R per year by calendar year (BrightFunded weights):**

| 2014 | 2015 | 2016 | 2017 | 2018 | 2019 | 2020 | 2021 | 2022 | 2023 | 2024 | 2025 | 2026 (Jan–Oct) |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| 52.6 | 30.8 | −9.9 | 70.5 | 7.7 | 5.3 | 134.7 | 102.8 | 143.7 | 92.6 | 153.2 | 156.5 | 89.6 |

**Findings:**
- **2014–2019 earned about a fifth of 2020–2026:** roughly 26 R/yr against about 125. This also shows in the earlier single-price runs over 2014–2019. Indices and RJ were already weak there, and the gold strategies are weaker again on bid/ask:

  | Strategy | 2014–2019, single price (R/yr) | 2014–2019, bid/ask (R/yr) |
  |---|---|---|
  | RG | 20.6 | 7.3 |
  | AC | 23.1 | 7.0 |
  | GS | 4.0 | −3.6 |
  | SD | −3.7 | −11.9 |

- **Most of the portfolio's edge comes from 2020 onward.** Treat 2020–2026 results as the good regime, not the average.
- **Data caveat:** from 2015-05 to 2018-03, Dukascopy's US100, US500 and GER40 CFDs have no bars between about
  21:00 and 06:00 UTC. The overnight session is missing. Index strategies that use overnight or early-morning hours
  (NO, NM, VB, RB) are not reliable for those 35 months. Gold and USDJPY data are complete.

## Correction 2026-11-15: market entries and OCO (Range6J USDJPY / Gold, RangeDE40)
When price is already beyond a side at order time, the EA enters at market and its OCO (OnTradeTransaction + the
safety net in Process) deletes the opposite stop order. The backtest only cancelled the opposite order when a *pending*
order filled, so after a market entry was stopped out it could take a second, reverse trade the same day.
Fixed in `gold4.run_range6j` and `others.run_rangede40`. Re-run on the same data, the only change is that these trades
disappear (no other trade changes):

| Strategy | Extra trades removed (Oct 2013 .. Oct 2026) | Their R |
|---|---|---|
| RJ | 11 | +19.5 |
| RG | 81 | −3.5 |
| RB | 6 | −1.0 |

`results_2013/trades_m1l_*.csv` now hold the corrected trades. Results written before this date overstate RJ by about
1.5 R/yr. They also overstate the SAPSAN portfolio by about 1.4 R/yr (RG has weight 0.5).
