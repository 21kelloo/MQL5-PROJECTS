# LHD variants (user's request 2026-11-21, after the optimisation result): rules fixed before running

Symbols, data, server time, costs, R units, in-sample (USTEC 2013-06..2019, gold 2008..2019) / out-of-sample
(2020..end) split and the selection rule are the same as SPEC_opt.md, unless stated here.

## A. Early entry (stops inside the previous day's range)
Buy stop at prev high - f x (prev high - prev low), sell stop at prev low + f x range, f in {0.05, 0.10, 0.20}.
Placed only if ask < buy level / bid > sell level (as the EA). Stops, exits and order modes: the SPEC_opt grid
(10 stops x 13 exits x 2 modes) -> 780 versions per symbol. Selection: SPEC_opt rule (best in-sample net/DD with
>= 300 trades, neighbouring stop sizes PF >= 1.0); neighbours also share f.

## B. 200 EMA direction filter on the original levels (prev H/L +/- 10 points)
EMA(200) of D1 closes. Long stops only if the previous day's close > its EMA200, short stops only if < .
Same 260-version grid as SPEC_opt; same selection.

## C. Close beyond the level + momentum, then a scalp
- Bars M15 or H1 (server time). Signal: the first bar of the day whose BID close is beyond the previous day's
  high (long) / low (short); one long and one short signal per day at most.
- Momentum check: the signal bar's body (|close - open|) >= k x ATR(14) of that timeframe, k in {0.5, 1.0}.
- Entry at the next bar's open (ask for long, bid for short). Stop = signal bar's opposite end, or 1 x ATR(14) of
  the timeframe from entry. Target = RR x stop distance, RR in {0.5, 1.0, 1.5}. Anything still open is closed at
  23:55 server time (scalp: no overnight). Exits checked on M1 bid/ask, SL first if both in one bar.
- 2 TF x 2 k x 2 stops x 3 RR = 24 versions per symbol. Selection: best in-sample net/DD with >= 300 trades.

Pass for each chosen version: out-of-sample PF >= 1.10 and net R > 0. Three variants x two symbols = six picks,
so one pass among them is weak evidence.
