# ORB from an Instagram reel ("9:15-9:30 range, 15m body close, target 0.5R") on MNQ: rules fixed before running (2026-11-19)

Source: the reel's on-screen prompt (reel_prompt.png): "15-minute chart on MNQ1!. Mark the high and low of the range
between 9:15am and 9:30am New York time. When a 15-minute candle body closes above this range, enter long, stop loss
at the low of the breakout candle, target 0.5R. [Short mirrored.] Only one trade per day. Volatility filter: skip the
day if the opening range is larger than 1.5 times the 14-period ATR."
Reel claims (TradingView, from 2023): 714 trades, 72 % win, max DD USD 2,489; 2026: 80 % win, USD 8,849.

## Rules (gaps filled by the user's answers, before any result)
- 15m bars (New York time, aligned to the 18:00 session start). Range = the 09:15 bar (09:15-09:30) high/low.
- Filter: skip the day if range > 1.5 x ATR(14) of 15m bars (Pine ta.atr: Wilder RMA of true range over all 15m
  bars incl. overnight), ATR value at the 09:15 bar close.
- Signal: first 15m bar from 09:30 whose close > range high (long) or < range low (short); "body closes outside" =
  the close is beyond the range (user's choice). Signal bars up to the 15:30 bar (fills by 15:45 at the latest).
- Like typical Pine code: at the signal bar close, SL = signal bar low (long) / high (short), R = close - SL,
  TP = close + 0.5 R (short mirrored); market entry fills at the next bar open; skip if R <= 0. Exit by SL/TP, or flat
  at the 16:00 bar open. One trade per day, 1 MNQ contract (USD 2 per point).
- Fills: TradingView default emulator (open-high-low-close path; an SL/TP already passed at the entry open fills at
  the open), and the real 1-minute path inside each bar. Same engine code as research/pine_6am_mnq (Sim.walk).

## Data and costs
- Databento MNQ.v.0 1m, additive back-adjusted (already bought, research/pine_6am_mnq/build_mnq.py), 2019-05..2026-11-18.
- Raw (no costs) and costed: USD 2 RT + 1 tick (USD 0.50) on the entry (market) and on stop-loss and flat exits.
- Reported: whole period, 2023-01..2026-11 (the reel's window), 2026 alone, by year.
- Pass (costed, both fill paths): PF >= 1.10 over 2019-05..2026-11, net > 0 in 2019-05..2022-12 and in 2023-01..2026-11.
