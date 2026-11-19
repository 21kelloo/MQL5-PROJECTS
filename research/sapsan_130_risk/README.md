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
