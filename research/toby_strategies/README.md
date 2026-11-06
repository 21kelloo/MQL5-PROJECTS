# Toby (bmtrading.de) YouTube strategies: retest

Tested on Dukascopy data from 2007 to September 2023, spread included. Simulator: `toby_sim.py`.

| Strategy | Result | Decision |
|---|---|---|
| USDJPY time range (90/270, close 20:00) | Same as our Range6J. Dropping Tuesday doesn't hold up: 2007–19 Tuesday +0.06R per trade, Thursday was the weak day | Keep Range6J as is |
| Gold time breakout 03:30–05:30, SL 120%, exit 16:00, Thu/Fri only | Thu/Fri PF 1.42 from 2020, but in 2015–19 Mon–Wed beat Thu/Fri. Same-day correlation +0.68 with 6J Gold | Skip |
| **HiLo breakout GBPJPY, H2, 40 bars, width <= 150 pips, trail 45 pips** | 2007–15: PF 2.02, 8/8 years positive. 2015–23: PF 1.69, 8/9 years positive. Every nearby setting tested stays positive | **EA: `EAs_2026/SamuraiHiLo.mq5`** |
| Donchian mean reversion AUDCAD H1 (100 bars, 40% offset, SL 200% / TP 175%) | 1,803 trades, PF 1.19, 12/17 years positive, DD 1,418 pips. Trade count is 2x Toby's, so the offset rule may differ | Maybe later |
