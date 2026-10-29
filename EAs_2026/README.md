# MQL5 EAs (2026)

Current versions are in this folder; `sets/` holds tester/optimisation `.set` files (UTF-16, MT5 format); `older_versions/` keeps superseded builds (nas_gold v410–v430, Liquidity Hunter V2.x, etc.).

| EA | Notes |
|---|---|
| `nas_gold_v441.mq5` / `nas_gold_v440.mq5` | Main "nas & gold" portfolio EA (VaultBreak, Overnight ORB, SmashDay, GoldSpring, IBS, 6J range, Nas momentum). |
| `Liquidity_Hunter_V3.0.mq5` | Gold X9 engine + London model, prop protections (sets: `LH_V3_*`). |
| `PivotLadder.mq5` | D1 + H4 swing-rung breakout, ATR / % / candle stops, NasMom-style trailing (v2.00). |
| `BBSqueeze.mq5` | M15 Bollinger squeeze breakout. |
| `NasMomentum_5m.mq5`, `NasMom_GoldVWAP.mq5` | Nasdaq 5-min momentum (+ gold RSI-VWAP, dropped). |
| `IBS_MultiMarket.mq5`, `RangeBreakout_6J.mq5`, `InfluencerTrio.mq5`, `QS_SwingMR.mq5` | Portfolio candidates. |
| `AsianMR_4Pairs`, `TrendD1_Basket`, `SpecialORB_Fade`, `LondonBreakout_FX`, `WPR_ATH_Combo`, `VWAP_RSI`, `DailyVWAP` | Tested and judged no edge – kept for the record. |

All EAs hide the chart grid in OnInit and support fixed cash / fixed lot / % risk.
