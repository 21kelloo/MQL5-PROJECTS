# SPEC — six SAPSAN intraday strategies on CME futures (MNQ, gold)

Pre-registered 2026-11-29 before any result. Requested by Elyse: run the SAPSAN strategies that do not hold overnight
on futures (Gold range, RangeNAS, Vault Break, Night ORB) plus CE50 and NasMom with a rule that closes everything before
the CME daily close; show equity curves and statistics. **No parameter is changed or optimised**: every rule and number
is the SAPSAN default as coded in `EAs_2026/Sapsan_Portfolio.mq5` (1.30) and, for CE50, SAPSAN 1.10 (class CCE50).

## Data (Databento GLBX.MDP3, already downloaded; nothing bought)
- Nasdaq: MNQ continuous, one-minute OHLCV (trades), additive back-adjusted, 2019-05-06 → 2026-11-18.
  No bid/ask: market and stop fills get 1 tick (0.25) of adverse slippage, which also stands in for the spread.
- Gold: GC one-minute BID/ASK 2013-01 → 2019-12, MGC one-minute BID/ASK 2020-01 → 2026-10-30, ratio back-adjusted.
  Fills at bid/ask plus 1 tick (0.10) of adverse slippage on market and stop fills.
- Limit fills (take profit) at the exact level, no slippage. If a stop and a target are both reached inside one minute bar,
  the stop counts. In the entry minute, only the stop is checked.

## Clocks
CT = America/Chicago, NY = America/New_York, "server" = NY + 7 h (SAPSAN reference clock). Weekends skipped as SAPSAN does.

## Strategies (instrument, SAPSAN rules)
1. **Vault Break (VB)** — MNQ, long only. CT day. At the open of each 30-minute bar from 10:00 to 14:00 CT: previous
   30-min close > noise-up (open of the first minute at/after 00:00 CT + 0.30 × session ATR) and > VWAP (typical price ×
   volume from 00:00 CT to the previous minute). Buy at market, stop 75 points, target 40 points. Max 3 trades a day, one
   at a time. Time exit 14:30 CT.
   Session ATR (shared with Night ORB): true range of each 00:00–16:00 CT session, Wilder ATR(14) over sessions, simple
   average of the last 15 ATR values, using sessions before today only.
2. **Night ORB (NO)** — MNQ, long and short. Overnight range 23:00 CT (previous day) → 08:30 CT from 15-min bars;
   08:30 bar open in the top third → long bias, bottom third → short bias, middle → no trade. Opening range = the 08:30–08:45
   bar. From the 09:00 bar on, at each 15-min bar open before 14:30 CT: previous 15-min close beyond the opening range in the
   bias direction and ADX(14) on 15-min bars (MetaTrader formula) of that bar > 20 → market entry, stop 0.30 × session ATR,
   target 3R. One trade a day. Time exit 14:30 CT.
3. **RangeNAS (RN)** — MNQ. Server-time range 08:00–11:00 (01:00–04:00 NY), needs ≥ 18 five-minute bars. At 11:00:
   buy stop at the high, sell stop at the low (market entry if price is already beyond a side), stop at the opposite side,
   no target, first fill cancels the other. Close at 18:00 server (11:00 NY).
4. **Gold range (RG, Range6J gold)** — gold. CME day from 17:00 CT. Range 18:40–23:40 CT, needs ≥ 30 five-minute bars.
   Orders at 23:40 CT: buy stop at the high, sell stop at the low, stop = range size from the entry (= opposite side),
   market entry if already beyond, OCO. Close at 12:00 CT (Friday 11:55 CT).
   **Variant RG-1%** (Elyse runs this live): same, but the stop is 1 % of the fill price. Reported separately; the
   portfolio uses the coded version and is also shown with RG-1% instead.
5. **NasMom (NM)** — MNQ, long only. If the 08:30–08:35 CT five-minute candle closes above EMA(12) of five-minute closes,
   buy at market at 08:35 CT. Stop 0.6 % of the entry price (1 R). Trailing stop, checked at each new five-minute bar: once the
   best high since entry is ≥ 0.5 R above entry, candidate = best high − 6 × ATR(14, five-minute, simple average), used only
   if it is at or above the entry price and above the current stop. **New rule (Elyse): close at 15:55 CT**, before the CME
   16:00 CT close (the SAPSAN version had no time exit).
6. **CE50** — MNQ, long and short. Range = one-minute bars 07:30–08:29 CT (≥ 50 bars), midpoint. The 08:30–08:32 CT
   three-minute candle closes above the midpoint → buy, below → sell, at market at 08:33 CT. Stop at the other side of the
   range. At each new 15-minute bar: trail the stop to the best 15-minute swing (width 1) confirmed after the entry, only in
   the trade's favour; if price is already through the new level, close at market. Time exit 15:00 CT (already flat
   before the CME close). One trade a day.

## Session end (all strategies)
If the market stops for more than 45 minutes before a planned exit (CME daily halt or a holiday early close),
the position is closed at the close of the last minute before the break, so nothing is held across a close.

## Costs and size
- Commission $2.00 per micro contract round turn (MNQ $2/point, MGC $10/dollar).
- **R view:** every trade is one unit of risk (1 R = entry-to-initial-stop distance), net of commission for one contract.
  Portfolio R uses SAPSAN's default risk multipliers: RG 0.5, CE50 0.5, all others 1.0.
- **Dollar view:** a $50,000 account, base risk $250 (0.5 %) × the strategy multiplier. Whole micro contracts:
  floor(target risk / risk per contract); if that is 0, 1 contract is used when it risks at most 2 × the target, otherwise
  the trade is skipped.

## Output
Per strategy and for the portfolio (common period 2019-05 → 2026-10): trades, win %, profit factor, net R, average R,
maximum drawdown (R and $), worst day, longest time under water, net per year, daily-return correlation between
strategies, and equity curves (R and $). Nothing is selected or tuned on these results.
