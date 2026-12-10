# Three reel cards (Turnaround Tuesday DAX, IBS Nasdaq, ATR Candle gold) vs SAPSAN's own settings — pre-registered

Written **2026-12-10 before any run.** Source: three cards from an Instagram reel (user's screenshots), each claiming
"Backtest 2016-2026, real costs". Data: Dukascopy M1 bid/ask (repo), **2016-01-01 -> 2026-10-30**. Long-only unless stated.
Costs: real Dukascopy bid/ask at every fill (buy at ask, sell at bid) + 0.5 point extra slippage per fill on indices,
$0.10/oz extra per fill on gold. Halves reported: 2016-2020 and 2021-2026, and every year.

## 1. Turnaround Tuesday — GER40 (card: "Monday, buy if price is under its 40-day average; sell at Tuesday's close; no stop")
Daily close = Xetra close, the 17:29 Berlin M1 bar. SMA40 of daily closes (incl. Monday).
- **A (card):** Monday close < SMA40 -> buy at Monday 17:29 close (ask), sell Tuesday 17:29 close (bid).
- B (classic TT, reference): Monday close < Friday close -> same trade.  C: A and B together.
Result per trade in index points and % of price. Equity: 1 contract (points) and "1% of account per average day" (see IBS).

## 2. IBS — US100 (card: "5 min before the close, buy if price is in the bottom 10 % of the day's range; sell at a later
close in the top half of the range; no stop; sized so an average day is 1 % of the account")
Session 09:30-16:00 New York; decision at the 15:55 M1 bar close; IBS = (close - low) / (high - low) of 09:30..15:55.
- **CARD:** enter IBS <= 0.10; exit at a later 15:55 with IBS >= 0.50. No stop, no time limit, long only.
- **SAPSAN (SapSan1.03 defaults):** enter IBS <= 0.10 AND close > SMA200 (daily); short IBS >= 0.90 AND close < SMA200;
  exit IBS >= 0.70 (short <= 0.30) or close beyond the previous session's high (short: below its low), checked at 15:55;
  max 5 sessions; disaster stop 2 x daily ATR(14) checked on M1. SAPSAN-long-only also reported.
Also on US500 (SAPSAN trades both). Size: 1R = daily ATR(20) in points at entry ("average day = 1 %") -> R = points / ATR.

## 3. ATR Candle — XAUUSD H1 (card: "a 1-hour candle 2.5x normal size closes near its high or low: follow it;
TP 3.5 %, SL 0.5 %") = SAPSAN's ATRCandle (H1, range > 2.5 x ATR(200), close in the outer 25 % of the range,
SL 0.5 % / TP 3.5 % from the candle close, max 3 open).
Entry at the next M1 open after the H1 close (ask/bid); SL/TP on M1 bid/ask, stop first if both in one minute.
"Normal size" is not defined on the card: **SAPSAN ATR(200) is the main run**; ATR(14) and ATR(50) are reported as the
ambiguity check (not selected). 1R = 0.5 % stop.

## Pass mark (fixed now) — "the card's claim holds"
Net R / points > 0 after costs in BOTH halves, PF > 1.1 over 2016-2026, and positive in >= 7 of 11 years.
For IBS and AC, "his settings better than SAPSAN's" = higher net R AND higher PF over 2016-2026 on US100 / XAUUSD.

## Addendum A (2026-12-10, before the run): IBS combination grid + longs vs shorts (`ibs_grid.py`)
Same data, costs, decision time and R (points / ATR20) as section 2. Grid on US100 and US500, 48 runs each:

| Factor | Options |
|---|---|
| Exit | CARD (first later 15:55 with IBS ≥ 0.50, no time limit) or SAPSAN (IBS ≥ 0.70, or close beyond the previous high/low, max 5 sessions) |
| 200-day SMA filter | off / on (long only above it, short only below it) |
| Disaster stop on M1 | none / 2× / 3× / 4× ATR14 |
| Direction | long only / short only / both |

Short entry is IBS ≥ 0.90. A short exits on IBS ≤ 0.50 under the CARD exit, or on IBS ≤ 0.30 / close below the previous low under the SAPSAN exit.

**Reported per run:** net R, PF, max DD (R), net / max DD, worst trade, number of trades below −2R, both halves, and years positive.

**"Best" is fixed now:** the highest net / max DD among runs that pass the section-2 pass mark on BOTH indices, with the settings identical on both. Shorts are judged on their own ("short only") rows.
