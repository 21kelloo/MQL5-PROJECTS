# All our strategies on BTCUSD: rules fixed before running (user request, 2026-11-18)

Question: does any of our strategies have an edge on Bitcoin? No strategy is re-tuned for BTC.

## Data
- Dukascopy BTCUSD M1 BID+ASK. Main test 2020-01 .. 2026-10 (the user asked for this first).
- Converted to server time (New York + 7 h) with the same loader as SAPSAN (`ba_sims.load`). BTC trades 7 days a week;
  weekend bars are kept (Vantage BTCUSD also trades at weekends).
- Dukascopy's BTC spread is used as the cost. No commission, no swap (both depend on the broker). How long trades are
  held is reported so the swap can be judged.

## Strategies (same code as the SAPSAN / LH / CE50 tests, same parameters, same server times)
| Tag | Strategy | Notes for BTC |
|---|---|---|
| R6 | Range6 (RJ on USDJPY / RG on gold: same code and settings, so one run) | unchanged |
| AC | ATR Candle | unchanged (% stops) |
| DC | Donchian | unchanged (% stops) |
| GS | GoldSpring | unchanged |
| SD | SmashDay | unchanged |
| IB | IBS | unchanged (ATR stop) |
| NO | NightORB | unchanged |
| VB | VaultBreak | the EA uses fixed points (TP 40 / SL 75 on NAS). On BTC they become % of price: the same % that 40 / 75 points were of the median NAS100 price in 2020-2026 (the code's existing `pct` option). |
| RB | RangeDE40 | unchanged |
| NM | NasMom (long only) | unchanged (% stop) |
| CE50 | CE 50 % model (MAIN) | unchanged (New York clock, as in its NAS test) |
| LH | Liquidity Hunter, 9 Gold X9 presets, MINE+CAP | % stops unchanged. The two price-unit settings scale with price: duplicate distance $0.05 on gold -> the same % of price on BTC; tick 0.01 kept. Commission and swap set to 0. |

## Measures (R-based, as before)
Per strategy, 2020..2026-10: trades, win %, PF, net R, R/yr, max DD (R), positive years, median hold.

## Pass mark and next step
- Pass: PF >= 1.10 and net R > 0 over 2020..2026-10, and net R > 0 in both 2020-2022 and 2023-2026-10.
- Only passing strategies are then run on the earlier data. Dukascopy BTC history starts in 2017, so the earlier
  check is 2017..2019 (2013 is not possible). That check must also give PF >= 1.10 and net R > 0.
- All results, failures included, are reported. 12 strategies are tested, so one pass by luck is possible.
