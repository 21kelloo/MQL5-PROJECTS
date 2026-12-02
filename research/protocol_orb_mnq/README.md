# "The Protocol" overnight-bias ORB on MNQ — FAIL with a 15-min ATR stop; passes with SAPSAN's session-ATR stop

Rules in [SPEC.md](SPEC.md) (committed first). Code `protocol.py`. Same data/costs as fabio_orb_mnq. 1 R per trade.

| Stop | Trades | 2019–22 PF / net R | 2023–26 PF / net R | Max DD | Result |
|---|---|---|---|---|---|
| S1: 1 × ATR(14) 15-min (main) | 759 | 1.05 / +10.2 | 0.96 / −10.1 | 29.4 R | **FAIL** |
| S2: 0.30 × session ATR (Night ORB's stop) | 752 | 1.12 / +17.7 | 1.17 / +27.2 | 10.0 R | passes |

Days: 706 with no breakout in the bias direction, 478 where the first breakout failed ADX > 25.
For comparison, SAPSAN's own Night ORB on the same data (`../sapsan_futures`): 783 trades, PF 1.42, +123.7 R, max DD 8.7 R —
better than both Protocol versions.
