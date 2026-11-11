# Research specification (fixed BEFORE any backtest was run)

Written and committed before the first strategy result existed. Baseline rules below are not changed after seeing results.
Any later variant is reported as a separate, labelled experiment.

## 1. Data
- Source: GitHub `TheSnowGuru/Stocks-Futures-Financial-Time-series-Tick-Bar-Data`, commit `5fa48d39` (2024-09-13), H1 CSV files.
  README says timestamps are GMT (verified: FX weekly open = 22:00 GMT winter / 21:00 GMT summer = 17:00 New York).
  **Provenance UNVERIFIED.** The README does not name the vendor. The index files use Dukascopy instrument codes
  (`USATECHIDXUSD`, `USA30IDXUSD`, `DEUIDXEUR`), so a Dukascopy export is likely but not proven. It is never called Dukascopy data.
- Genuine Dukascopy feed (`datafeed.dukascopy.com`, `freeserv.dukascopy.com`) is blocked by the workspace network allowlist.
- One price series (no separate bid/ask), so costs are modelled with fixed assumptions (section 4).
- Instruments: AUDUSD, NZDUSD (primary), GBPJPY, XAUUSD, US100, US30, GER40 (added at the user's request).
- H4 and D1 are rebuilt from H1 on the New-York-close clock (day = 17:00 NY to 17:00 NY, H4 blocks aligned to 17:00 NY).
  Saturday/Sunday stub bars are dropped.

## 2. Periods (chronological, by trade entry time)
| | FX + gold (data from 2007) | Indices (data from mid-2013) |
|---|---|---|
| Train | start - 2014-12-31 | start - 2016-12-31 |
| Validation | 2015-01-01 - 2018-12-31 | 2017-01-01 - 2019-12-31 |
| Out-of-sample (untouched) | 2019-01-01 - 2023-09-11 | 2020-01-01 - 2023-09-11 |

Baseline parameters are fixed a priori (common textbook values), not fitted. Sensitivity grids are reported in full.
Walk-forward: rolling 4-year fit window, 1-year test, choosing among the small grid only, test years concatenated.

## 3. Execution model (all strategies)
- Signals use CLOSED H4/D1 bars only. Entry at the open of the next bar.
- Stops and trailing stops are checked on the H1 bars inside each H4/D1 bar, in time order. Inside one H1 bar the path is
  open-low-high-close for an up bar and open-high-low-close for a down bar. If an H1 bar opens beyond the stop, fill = open.
- Trailing / rule exits are recalculated at each H4/D1 close; rule exits fill at the next bar open.
- One position per strategy per instrument. No pyramiding. A new trade needs a new signal after the previous exit.
- Results in R. 1R = initial stop distance (entry minus initial stop). Fixed-fractional sizing, so R maps directly to % risk.

## 4. Costs (round trip, deducted from every trade)
| Instrument | Spread + commission + slippage (price units) |
|---|---|
| AUDUSD | 0.00020 (2.0 pips) |
| NZDUSD | 0.00025 (2.5 pips) |
| GBPJPY | 0.030 (3.0 pips) |
| XAUUSD | 0.40 |
| US100 | 2.0 |
| US30 | 3.5 |
| GER40 | 2.0 |
Swap/financing: 0.008% of entry price per night held (about 2.9% a year), charged in both directions (conservative).

## 5. Indicators (exact)
- ATR(n): Wilder smoothing of true range. TR = max(H-L, |H-Cprev|, |L-Cprev|).
- Donchian high N = highest high of the N bars BEFORE the signal bar. Donchian low N likewise.
- ROC(n) = C / C[n] - 1.
- Bollinger(20, 2): SMA20 of close +/- 2 population std. Bandwidth BW = (upper - lower) / middle.
  Squeeze percentile = rank of today's BW within the previous 250 bars (past only).
- Choppiness CHOP(14) = 100 * log10( sum(TR,14) / (max(H,14) - min(L,14)) ) / log10(14). Low = trending.
- Efficiency ratio ER(n) = |C - C[n]| / sum(|C - Cprev|, n).
- Chandelier trail (long) = highest high since entry - k x ATR(14), updated at each bar close, only moves in the trade's favour.

## 6. Strategies (baseline)
Common exit for all trend systems: initial stop 2.0 x ATR(14) from entry, chandelier trail 3.0 x ATR(14), no fixed target,
plus the strategy's own rule exit. Short = mirror of long.

**A. Donchian 20 + ATR.** Long when close > Donchian high 20 and previous close <= its Donchian high 20 (fresh breakout).
Rule exit: close < Donchian low 10.

**B. Donchian 55 + ATR.** As A with 55-bar entry channel and 20-bar exit channel.

**C. Bollinger squeeze + ROC.** Squeeze = BW percentile <= 20 on any of the last 5 bars. Long when close > upper band,
ROC(10) > 0 and a squeeze was active. Rule exit: close back below the middle band.

**D. Donchian 20 + ROC + Choppiness.** A's entry plus ROC(10) > 0 (long) and CHOP(14) < 50.
Ablation: A + ROC only, A + CHOP only, A + both. Exit as A.

**E. Volatility expansion + efficiency ratio.** Expansion = ATR(14)/ATR(100) > 1.2. Direction = sign(C - C[20]).
Signal when ER(20) > 0.30 AND expansion are both true on this bar and were not both true on the previous bar.
Rule exit: none beyond the common stops, plus a 50-bar time stop.

**F. Breakout + retest.** Breakout: close > Donchian high 20 (level L = that channel high). Then within the next 10 bars,
wait for a retest bar: low <= L + 0.25 x ATR and close > L. Enter at the next open. Initial stop = L - 1.0 x ATR (below the
broken level), then the chandelier trail. Setup cancelled if a bar closes < L - 0.5 x ATR or 10 bars pass. Exit as A.

## 7. Sensitivity grids (small, reported in full)
A: N {15, 20, 30} x (stop, trail) {(1.5, 2.5), (2, 3), (3, 4)}. B: N {40, 55, 70} x same stops.
C: percentile {10, 20, 30} x ROC {5, 10, 20}. D: CHOP {45, 50, 55} x ROC {5, 10, 20}.
E: expansion {1.1, 1.2, 1.4} x ER {0.2, 0.3, 0.4}. F: wait {5, 10, 20} x tolerance {0.1, 0.25, 0.5} ATR.

## 8. Metrics
Trades, wins, losses, win rate, profit factor (gross win / gross loss in R), net R, average R (= expectancy per trade),
max drawdown in R (closed-trade equity), Sharpe and Sortino (daily R series, annualised x sqrt(252)),
recovery factor (net R / max DD), average holding time, max consecutive losses, average win / average loss,
average MFE / MAE (in R, from H1 path), total costs in R (spread + swap).
Concentration check: net R with the best 5% of trades removed.

## Addendum A (2026-11-11, before any Dukascopy result existed)
Genuine Dukascopy data became available (user allowed `datafeed.dukascopy.com`). Downloaded directly from
`https://datafeed.dukascopy.com/datafeed/<SYM>/<YYYY>/<MM-1>/{BID,ASK}_candles_hour_1.bi5` (code: `duka_download.py`).
- Execution uses real bid/ask: longs enter at the ask and exit at the bid, shorts the reverse; long stops trigger on the
  bid, short stops on the ask. Signals and indicators use bid bars.
- Costs on top of the real spread (commission + slippage, round trip): AUDUSD/NZDUSD 0.9 pip, GBPJPY 0.9 pip,
  XAUUSD 0.10, US100 0.5, US30 1.0, GER40 0.5 points. Swap as before.
- Periods unchanged (train / validation / OOS end 2023-09-11); earlier Dukascopy years extend train.
  NEW: 'fresh' = 2023-09-12 to 2026-10-31, never seen by any earlier test - the only truly untouched period.
- Rules, parameters and grids unchanged.
