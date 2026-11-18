# GER40 breakout of the last X candles -> NAS100 at 09:29 New York: rules fixed before running (user idea, 2026-11-18)

- Data: Dukascopy M1 BID+ASK GER40 + US100, Oct 2013 .. Oct 2026. GER40 candles built from BID M1 bars on the
  Frankfurt clock (M15 on the quarter hour, H1 on the hour).
- Break: a completed GER40 candle whose CLOSE is above the highest high of the X candles before it (long) or below
  their lowest low (short). The X candles may be from earlier hours / the previous day.
- Counts if the candle starts at or after 09:00 Frankfurt and has finished by 09:25 New York. The first break of
  the day gives the direction. No break = skip the day. No NAS confirmation.
- Versions: M15 X=4, M15 X=8, H1 X=4.
- NAS100: enter at the open of the 09:29 NY M1 bar (buy ASK / sell BID). Exit at the open of 10:00 NY or 10:30 NY
  (longs on BID, shorts on ASK). No stop / target. Spread paid, no commission. 3 x 2 = 6 versions.
- Reported per period (2013-10..2019, 2020..2026-10): all trades, longs only, shorts only (n, win %, PF, avg %, t).
  Control: always long / always short over the same times on every day.
- Pass (both periods): PF >= 1.10, average > 0, and better than the same-direction trade on every day.
- Note: about 40 variants have now been tried on the GER40 -> NAS idea, so a pass by luck is likely; read any pass with care.
