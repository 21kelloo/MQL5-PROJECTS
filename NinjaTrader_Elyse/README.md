# NinjaTrader 8 strategies (NQ / MNQ)

| File | What it is |
|---|---|
| `MultiRangeBreakoutV2.cs` | Multi-range breakout (6:00 / 9:00 / 14:00 ranges), unmanaged orders, Longs+Shorts or Longs-only. **Live set:** 3m chart RR 1, 15m chart RR 0.5, 1h chart RR 0.5. |
| `ElyseVaultBreakNT8.cs` | Vault Break, standalone. Run on a 1-minute chart. |
| `ElyseNightORBNT8.cs` | Night ORB, standalone. Run on a 1-minute chart. |
| `ElyseIntradayNT8.cs` | All-in-one version (VB + NO + MR) v2.6 – kept for reference. |
| `backups/` | Earlier ElyseIntradayNT8 versions and the original MultirangeBreakout.cs. |

## Install
Copy the `.cs` files into `Documents\NinjaTrader 8\bin\Custom\Strategies\`, open the NinjaScript Editor and press **F5**.

## Lucid evaluation settings used
* 25K account: FixedCashRisk 60–75, MaxContracts 6, MinContracts 1 per chart (20-micro limit).
* 50K account: about $100 per strategy for ~99% pass rate (see `quant_research/claude_analysis/multirange_timeframes`).
* Backtest with Order Fill Resolution = High, trading hours "CME US Index Futures ETH".
