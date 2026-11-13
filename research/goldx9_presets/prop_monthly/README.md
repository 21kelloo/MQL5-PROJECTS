# Monthly 10k BrightFunded challenges, SAPSAN + Liquidity Hunter (existing trades, no new backtest)

`prop_monthly.py`: buy one 2-Step Classic 10k challenge on the first trading day of each month, Jan..Oct, and count
to 30 Oct. Risk 0.75 % per R in the challenge and 0.25 % per R when funded.
- **Rules** (fundedtrading.com, checked 8 Jul 2026): phase 1 +10 %, phase 2 +5 %, 5 trading days per phase.
  Daily loss: $500 below the previous day's end balance. Max loss: static at $9,000. First payout 7 days after the first
  funded trade, then every 14 days, 80 % split. Fee assumed $95, refunded with the first payout.
- **Simplifications:** closed trades only, so floating loss is not modelled. Each new phase starts the next trading day.

Plans:
- **SAFE:** SAPSAN (BrightFunded weights) + Liquidity Hunter, with Liquidity Hunter's nine strategies = 1 R together.
- **2X:** the same, with Liquidity Hunter = 2 R.
- **SAPSAN alone.**

Outputs:
- `output.txt`: per-account results for 2026, and the same plan started in every year 2014–2026.
- `every_year.csv`: the per-year summary.
- `safe_vs_2x.csv`: R/yr, drawdown, Sharpe and worst days for each plan.
