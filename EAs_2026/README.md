# MQL5 EAs (2026)

Current versions are in this folder; `sets/` holds tester/optimisation `.set` files (UTF-16, MT5 format); `older_versions/` keeps superseded builds (nas_gold v410–v430, Liquidity Hunter V2.x, etc.).

| EA | Notes |
|---|---|
| `Sapsan_Portfolio.mq5` | **Current** portfolio EA, renamed SAPSAN 1.0 (formerly nas & gold v4.42). Same 11 strategies and risk engine; new canvas dashboard (status pill, equity/today cards, open-risk and daily-loss bars, strategies grouped by market, minimise button). New inputs: InpDashAccent, InpDashStartMin. |
| `nas_gold_v442.mq5` | Previous version (v4.42). "nas & gold" portfolio EA. v4.42: Range6J trades USDJPY + XAUUSD (range 100-400 = 19:40-00:40 NY, gold at 0.5x risk), restart-safe, no late entries, Friday 11:55 CT close. Backtest 2020-2026 with weights (AC/GS/SD/NM 0.5, IBS 1.5): net ~$955k on $1k risk, max DD ~$41k. |
| `nas_gold_v441.mq5` | Previous version (USDJPY 6J only, 300-600). |
| `Liquidity_Hunter_V3.0.mq5` | Gold X9 engine + London model, prop protections (sets: `LH_V3_*`). |
| `PivotLadder.mq5` | D1 + H4 swing-rung breakout, ATR / % / candle stops, NasMom-style trailing (v2.00). |
| `BBSqueeze.mq5` | M15 Bollinger squeeze breakout. |
| `NasMomentum_5m.mq5`, `NasMom_GoldVWAP.mq5` | Nasdaq 5-min momentum (+ gold RSI-VWAP, dropped). |
| `RangeBreakout_6J.mq5` | v2.00 standalone: USDJPY + XAUUSD from one chart, R:R take profit, optional HTF EMA filter, restart-safe. |
| `IBS_MultiMarket.mq5`, `InfluencerTrio.mq5`, `QS_SwingMR.mq5` | Portfolio candidates. |
| `AsianMR_4Pairs`, `TrendD1_Basket`, `SpecialORB_Fade`, `LondonBreakout_FX`, `WPR_ATH_Combo`, `VWAP_RSI`, `DailyVWAP` | Tested and judged no edge – kept for the record. |

All EAs hide the chart grid in OnInit and support fixed cash / fixed lot / % risk.

- `RangeBreakout_Duo.mq5` (2026-11-19): standalone DE40 range breakout for two symbols (default GER40 + USTEC), each with its own range start / range end / close time in server time, SL opposite side or midpoint, optional TP in R, own magic and risk multiplier. Slot 2 default times are untested placeholders. Not compiled here (no MetaEditor in this workspace).
- `Sapsan_Portfolio.mq5` 1.30 (2026-11-19): strategy 3 = RangeNAS (RangeDE40 rules on NAS100, own times/magic 770052, optional midpoint SL / TP in R / directions), off by default. Not compiled here.
- `LHD_EMA_Duo.mq5` (2026-11-21): daily high/low breakout with D1 EMA200 filter, USTEC (0.5% stop, TP 3R) + XAUUSD (0.5 ATR stop, TP 3R + trailing), the settings that passed research/lhd_ustec variant B. Not compiled here.
