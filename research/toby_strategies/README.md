# Toby (bmtrading.de) YouTube strategies: retest

Tested on Dukascopy data from 2007 to September 2023, spread included. Simulator: `toby_sim.py`.

| Strategy | Result | Decision |
|---|---|---|
| USDJPY time range (90/270, close 20:00) | Same as our Range6J. Dropping Tuesday doesn't hold up: 2007–19 Tuesday +0.06R per trade, Thursday was the weak day | Keep Range6J as is |
| Gold time breakout 03:30–05:30, SL 120%, exit 16:00, Thu/Fri only | Thu/Fri PF 1.42 from 2020, but in 2015–19 Mon–Wed beat Thu/Fri. Same-day correlation +0.68 with 6J Gold | Skip |
| **HiLo breakout GBPJPY, H2, 40 bars, width <= 150 pips, trail 45 pips** | 2007–15: PF 2.02, 8/8 years positive. 2015–23: PF 1.69, 8/9 years positive. Every nearby setting tested stays positive | **EA: `EAs_2026/SamuraiHiLo.mq5`** |
| Donchian mean reversion AUDCAD H1 (100 bars, 40% offset, SL 200% / TP 175%) | 1,803 trades, PF 1.19, 12/17 years positive, DD 1,418 pips. Trade count is 2x Toby's, so the offset rule may differ | Maybe later |

## Batch 2 (GBPCAD H1, 2007–2023.9, 3 pip cost, swap not included)
| Strategy | Result | Decision |
|---|---|---|
| Stochastic K10, level 95/5, close on the opposite signal, no SL (Toby's best) | PF 1.32, +14,709 pips, DD 3,857 pips, 12/17 years positive. 2007–11 (before his test data) +1,703. Always in the market, no real stop | Weak return for the drawdown; maybe later |
| Same with an emergency SL of 100 pips | PF 1.18, DD 4,798 | Worse |
| Stochastic defaults (K21, level 80) | PF 1.11, 2022–23 negative | No |
| Bollinger 21/2, SL 10 pips, TP 50 pips, exit at the middle band | PF 0.75, 0/17 years positive | Dead |
| Bollinger with a wider SL | PF 0.95–1.04 | Dead |
| MA ± ATR pullback (video incomplete, generic version) | PF 0.94–1.00 | Dead |
