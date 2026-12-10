# SAPSAN Liquidity Hunter (the nine Gold X9 presets) on REAL TICKS 2026 — pre-registered

Written **2026-12-10, before any run.** Question: how do SAPSAN's nine LH strategies (S1-S9, magics 770101-770109) do on
Vantage's own raw-spread gold ticks in 2026 — alone and together at SAPSAN's default risk?

## Presets
Read from `research/sapsan files/SapSan1.03.mq5` (InpLH1_* .. InpLH9_*), all nine on. Checked before writing: identical,
value by value, to `research/goldx9_presets/results/presets_used.csv` (0 differences). Nothing is tuned.
Shared: min distance price->swing 0.02 %, duplicate 0.05, same-level block off, no new orders 30 min either side of server
midnight, Mon-Fri, both directions, spread filter off (InpLH_MaxSpreadPts = 0, as SAPSAN default).

## Engine
`research/goldx9_presets/goldx9.py` (the tested port of the V4.0 / SAPSAN LH logic), changed ONLY where ticks allow more truth:
- The EA logic (expiry, management on new exit-TF bars, open-risk cap, entries on new rescan bars) runs at the FIRST TICK of
  each server minute with that tick's bid/ask — as before (the M1 bar open).
- Broker-side events use every tick: a buy stop fills at the first tick whose ASK reaches the entry, AT THAT TICK'S ASK
  (sell: BID); stops and targets close at the first tick through the level, at that tick's price. No "stop first" assumption.
- Fractal bars (D1/H4/H1) in server time from BID minute bars. 2026 from Vantage ticks; the warm-up history before
  2026-01-01 (D1 presets need ~230 days) from Dukascopy M1 bid candles, converted to server time (NY+7).

## Data
Main: Vantage raw XAUUSD+ ticks 2026-01-02 -> 2026-12-08 (server time = MT5 time). Cross-check: Dukascopy ticks 2026 (real
ask), UTC -> server time. Positions still open at the end are not counted.

## Costs
Real spread on every fill and exit (ticks), commission $6 per lot round trip (= 0.06 per ounce; Vantage raw), swap 0.008 % of
price per night held (as the goldx9 research).

## Runs
- **SOLO**: each strategy in R, no cap (1R = SL % x requested entry).
- **SAPSAN default**: all nine together risk InpLH_RiskMult 2.5 x base risk 1 % = 2.5 %, split by weight (S1-S8 = 1, S9 = 0.5);
  open-risk cap InpLH_CapX 2.5 x 2.5 % = 6.25 %. Results in % of the starting balance, not compounded, no lot rounding.

## Reported
Per strategy: trades, win %, PF, avg R, net R, max DD in R, month-by-month R, exit split, entry slippage on fills (points).
Portfolio: % per month, max DD %, worst day %, equity curve. Same tables on Dukascopy ticks.

## Pass mark (fixed now)
- A strategy **passes** if its SOLO 2026 PF >= 1.10 and net R > 0 on Vantage ticks.
- The **SAPSAN LH block passes** if the SAPSAN-default run is positive for 2026 with max DD < 10 %, AND it is also positive
  on Dukascopy ticks (feed check — the own-set LH failed that check).
