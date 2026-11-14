# Daily profit lock for SAPSAN 1.20 + Liquidity Hunter 2.5X: rules fixed before running

Question: does a daily "lock in profit" rule (close everything after the day gives back part of its peak) beat
letting trades run? Everything below is written before any result and is not changed afterwards.

## Trades and data (no new strategy backtest)
- **SAPSAN 1.20 trades:** `research/sapsan_bidask/results_2013` (corrected 2026-11-15), BrightFunded weights:
  RJ 1, RG 0.5, AC 0.5, DC 1, GS 0.5, IBS 1.5 + 1.5, NO 1, VB 1, RB 1, NM 0.5.
- **Liquidity Hunter trades:** `research/goldx9_presets/results/trades_MINE+CAP.csv.gz`, at 2.5X.
- **Prices for open trades:** Dukascopy M1 BID and ASK closes (XAUUSD, US100, US500, USDJPY, GER40), server time
  New York + 7 h. Window Oct 2013 .. Oct 2026.
- **Open value of a trade, each minute:** weight × direction × (price − entry) / stop distance, valued on the BID close
  for longs and the ASK close for shorts. After it closes, its final R (costs included).

## The day and the rule
- **Day:** the server day (00:00–24:00 server).
- **Day P/L at minute t:** the change since the start of the day of all trades' values (closed + open), in R.
- **Rule LOCK(X):** once the day's P/L has reached +X R, if it falls back to half of the day's highest P/L:
  - every open trade is closed at that minute's price, including trades opened on earlier days;
  - no trade that opens later the same day is taken.
- **Tested values (no others):** X = 3, 5 and 8 R. At 0.5 % per R that is 1.5 %, 2.5 % and 4 % of the account.
- **Baseline:** no lock. It uses the same minute-by-minute valuation, so all results are measured the same way.
- **Simplification:** the close happens at the M1 close where the rule triggers, with no extra slippage.

## Reported
- **Per variant and period** (2013-10..2019, 2020..2026-10):
  - R per year;
  - max drawdown (end-of-day values);
  - worst day;
  - days of −5 R or worse;
  - how often the lock fired;
  - R given up on trades closed early (their value at the lock vs their real final R).
- **Prop results:** challenge pass rate (2-step, 0.75 % per R, as in `goldx9_presets/passrate`) and funded 12-month
  survival at 0.25 %, from the daily results.

## Pass mark
A lock is recommended only if, in **both** periods, its R per year is at least the baseline's and its max drawdown is
not higher. If none passes, the advice is to let the trades run.
