# Fabio NY 30-min ORB on MNQ — FAIL (both directions); long-only passes

Rules in [SPEC.md](SPEC.md) (committed first). Code `fabio.py` (engine `../sapsan_futures/sf.py`). MNQ 1-min 2019-05 → 2026-11,
$2/contract + 1-tick slippage. Delta filter not testable (no order-flow data; the reel drops it anyway).
Note: the first run had a bug (short targets placed at the stop); fixed before any conclusion, numbers below are the fixed run.

| Version (1 R per trade) | 2019–22 PF / net R | 2023–26 PF / net R | Max DD | Result |
|---|---|---|---|---|
| Both directions (main) | 1.05 / +17.1 | 1.12 / +42.2 | 21.2 R | **FAIL** (first half < 1.10) |
| Long only (reported) | 1.11 / +22.2 | 1.19 / +39.8 | 11.0 R | passes both halves |

Sizing claim (both directions, whole period): fixed 2 MNQ per trade → +$20,085, max DD $12,131;
fixed $500 risk per trade → **+$29,156, max DD $6,196**. Equal-$ risk raises net ~45 % and halves the drawdown here
(the reel claims +86 %). By year (net R, both): 2019 −3.7, 2020 −5.4, 2021 +7.5, 2022 +18.7, 2023 +9.2, 2024 +21.8, 2025 +8.7, 2026 +2.5.
