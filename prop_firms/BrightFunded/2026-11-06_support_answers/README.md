# BrightFunded – written answers from support (6 Nov 2026)

Live chat with **LEO, Customer Support Specialist**, brightfunded.com, 6 November 2026, before buying a 2-Step Classic account. Screenshots in this folder.

## Questions asked
1. Is there ANY daily loss limit or risk cap on funded accounts other than the published 5% daily / 10% max? Some traders report 1%.
2. On a funded account, what happens if my EA opens a trade inside the 5-minute news window: breach, or only profit removed?
3. Is Rwanda accepted for KYC and payouts, and is the first payout 7 or 30 days after the first funded trade?

## Answers (verbatim)

**1) Published daily and maximum loss limits**
On funded accounts the drawdown limits are the ones published for your plan (for example 5% daily and 10% maximum on 2-Step Classic). There is no separate published "1%" daily loss rule that applies to every funded account. In some cases, after the Risk Team reviews an account, a temporary risk measure such as a tighter daily risk limit can be applied. That is assessed case by case and is not something Support can confirm in advance.
- https://help.brightfunded.com/en/articles/12291765-how-does-my-daily-permitted-loss-work
- https://help.brightfunded.com/en/articles/9268287-how-do-i-obtain-my-funded-account

**2) Expert Advisor trade inside the funded news window**
On a funded account, opening, closing, stop-loss or take-profit fills, and stop orders inside the 5 minutes before to 5 minutes after a restricted high-impact news event on the targeted instruments count as a soft breach. That means the profit on that trade is removed. It is not a hard breach by itself, so the account is not closed for that reason alone, and losses on that trade are not compensated. The same applies if an Expert Advisor opens the trade.
- https://help.brightfunded.com/en/articles/9241694-can-i-trade-news

**3) Rwanda, KYC, and first payout timing**
Rwanda is not on the BrightFunded CFD restricted countries list, so traders from Rwanda can complete KYC and request payouts under the normal process (Sumsub handles verification). The first payout can be requested 30 days after the first trade on the funded account, then every 14 days by default. If the Weekly Payouts add-on was selected at checkout, the first payout is still available after those 30 days, and later requests follow a 7-day cycle instead of 14. Payouts are available via USDC (ERC-20) or EUR bank transfer.
- https://help.brightfunded.com/en/articles/9286630-what-countries-are-restricted-at-brightfunded
- https://help.brightfunded.com/en/articles/9268736-how-does-my-reward-split-work-on-my-funded-account
- https://help.brightfunded.com/en/articles/11468668-how-can-i-request-my-payout
- https://help.brightfunded.com/en/articles/9973224-how-to-complete-the-kyc-verification-process

## What it means for the SAPSAN portfolio EA
- Published limits apply (5% daily / 10% max on 2-Step Classic); the Risk Team may tighten an individual account after review, case by case.
- Funded news window (±5 min, high-impact, targeted instruments): profit on that trade removed (soft breach), account not closed.
- Rwanda accepted; first payout 30 days after first funded trade, then every 14 days.
- Plan: challenge 0.5% risk, funded 0.2% risk, InpMaxOpenRiskPct 2.5, SmashDay off.
