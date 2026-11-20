# SAPSAN 1.30 MT5 report (user's run, Tickmill, USTEC chart, 2020-01-01 .. 2026-11-19, 100k, fixed USD 500 base risk, LH x5, LH cap x5)

Deals parsed from the HTML report and matched to strategies by order comment (26,020 trades; net matches the report,
USD 916,246). Report: PF 1.29, max equity DD USD 35,474.
- RangeNAS (RN_v1) and RangeDE40 (RB_v4) were BOTH set to USTEC 08:00-11:00, close 22:00: identical 1,774 trades each,
  so that strategy ran at double risk. RangeDE40 traded no DE40 in this run.
- Same trades re-weighted (closed-trade P&L, approximate: the LH cap x5 used here was not changed back):

| setup | net USD | max DD USD | net / DD | worst day | worst month |
|---|---|---|---|---|---|
| as run | 916,246 | 33,826 | 27.1 | -5,298 | -10,828 |
| new risk, duplicate removed | 807,720 | 25,506 | 31.7 | -4,799 | -10,334 |
| old risk (others x2, LH same USD), duplicate removed | 1,445,434 | 42,194 | 34.3 | -9,020 | -20,116 |
| new risk, no USTEC range breakout | 699,194 | 21,603 | 32.4 | -4,299 | -10,997 |

USTEC range breakout by year (one copy, USD): 2020 +4,370, 2021 +29,247, 2022 +17,267, 2023 -1,654, 2024 +28,743,
2025 +2,046, 2026 +28,508. Monthly correlation with the rest of the portfolio -0.01; LH vs the rest 0.05.
Per strategy: by_strategy.csv. Raw report and trade list not uploaded (size rule).

## Run 2 (user, 2026-11-20): base USD 1,000, LH x2.5 cap 2.5, NM/AC/RB/RN x0.5, RB = USTEC close 18:00, RN = USTEC close 22:00
Report: net USD 1,344,107, PF 1.29, max equity DD USD 47,338 (balance 41,377). 25,677 trades matched to strategies.
RB and RN take the same 1,769 entries (same range, same times); only the close differs (18:00 vs 22:00), so together
they are one USTEC breakout at x1.0 with half closed at 18:00 and half at 22:00. RB +60,361 (2020 -17,053), RN +108,526.

| setup (same trades, closed P&L) | net | max DD | net / DD | DD in base risks | worst day | worst month |
|---|---|---|---|---|---|---|
| as run | 1,344,107 | 41,377 | 32.5 | 41.4 | -7,959 | -21,194 |
| RN off | 1,235,580 | 40,095 | 30.8 | 40.1 | -7,459 | -21,724 |
| RB off | 1,283,746 | 42,663 | 30.1 | 42.7 | -8,071 | -23,274 |
| both off | 1,175,219 | 42,215 | 27.8 | 42.2 | -7,571 | -23,803 |
Run 1 as run: net/DD 27.1.

## Run 3 (user, 2026-11-20): as run 2 but RB = DE40 (close 18:00), RN = USTEC (close 22:00), both x0.5
Report: net USD 1,337,230, PF 1.30, max equity DD 51,596 (balance 45,167), 5 symbols, 25,606 trades.
RangeDE40 on DE40: 1,698 trades, +50,590, PF 1.18, own DD 9,077; by year 2020 -5,197, 2021 +8,113, 2022 +16,921,
2023 +2,057, 2024 +13,117, 2025 +12,255, 2026 +3,324. Monthly correlation with the rest 0.02.

| setup | net | max DD | net / DD | worst day | worst month | losing months |
|---|---|---|---|---|---|---|
| run 2 (USTEC breakout twice) | 1,344,107 | 41,377 | 32.5 | -7,959 | -21,194 | 15 / 83 |
| run 3 as run | 1,337,230 | 45,167 | 29.6 | -7,857 | -25,775 | 12 / 83 |
| run 3, RB x1.0 | 1,387,820 | 48,672 | 28.5 | -7,996 | -28,337 | 12 |
| run 3, RB off | 1,286,640 | 42,579 | 30.2 | -8,066 | -23,212 | 15 |
| run 3, RN off | 1,228,659 | 44,540 | 27.6 | -7,357 | -26,304 | 14 |
