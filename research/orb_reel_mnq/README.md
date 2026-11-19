# Reel ORB on MNQ (SPEC.md): FAIL

1,946 days, 343 skipped by the ATR filter, 1,599 trades (840 long, 759 short), 1 MNQ. Median planned risk 58 points
(the breakout candle is usually much bigger than the 22-point opening range), target 0.5 R.

| costed (USD 2 RT + 1 tick) | trades | win % | PF | net USD | max DD |
|---|---|---|---|---|---|
| 2019-05..2026-11 (1m path) | 1,599 | 67.9 | 0.98 | -1,479 | 5,913 |
| 2019-05..2022-12 | 792 | 65.8 | 0.86 | -4,654 | 5,028 |
| 2023-01..2026-11 (reel's window) | 807 | 69.9 | 1.08 | +3,176 | 1,848 |
| 2026 | 188 | 70.2 | 1.11 | +1,566 | 1,848 |

TradingView-default path: same picture (whole period PF 0.99, -829). Raw (no costs) whole period PF 1.04-1.05.
By year (costed, 1m path): 2019 -370, 2020 -2,192, 2021 -538, 2022 -1,555, 2023 -132, 2024 +922, 2025 +820, 2026 +1,566.
Average win +66, average loss -142: at a 0.5 R target, about 68 % wins is break-even after costs.
The reel's numbers start in 2023, the start of the only good stretch. Its 2026 profit (USD 8,849) is about 5.6x ours on
1 MNQ, but at 5-6 MNQ the drawdown would be about 10,000, not the 2,489 it shows, so its settings or sizing differ
from the prompt it shows.
