# GER40 first 15/30-min candle colour -> NAS100 at 09:29 New York: rules fixed before running (user idea, 2026-11-18)

- Data: Dukascopy M1 BID+ASK GER40 + US100, Oct 2013 .. Oct 2026, real Berlin / New York clocks.
- GER40 first candle (BID): open of the 09:00 Frankfurt M1 bar, close of the last M1 bar before 09:15 (or 09:30).
  Close > open = bullish -> buy NAS; close < open = bearish -> sell NAS; equal = skip.
- NAS100: enter at the open of the 09:29 New York M1 bar (buy ASK / sell BID). Exit at the open of the bar
  15 min or 30 min after entry (09:44 / 09:59 NY), longs on BID, shorts on ASK. No stop / target. Spread paid, no commission.
- Variants: candle 15m / 30m x hold 15m / 30m = 4. No others.
- Control: always long over the same times.
- Pass (both 2013-10..2019 and 2020..2026-10): PF >= 1.10, average > 0, and better than always long.
- Note: 16 variants have now been tried on this idea, so a single pass by luck becomes more likely; the pass must hold in both periods.
