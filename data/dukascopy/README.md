# Dukascopy BID + ASK candles

Genuine Dukascopy data, downloaded straight from the public Dukascopy datafeed
(`https://datafeed.dukascopy.com/datafeed/...`) with `scripts/duka_fetch.py` and decoded with `scripts/duka_build.py`.
This is not MT5, Vantage or Tickmill data. Nothing is filled, smoothed or adjusted.

| Folder | Content |
|---|---|
| `H1/<SYM>_H1_bidask.csv.gz` | hourly BID and ASK candles, whole Dukascopy history up to 2026-10-30 |
| `M1/<SYM>/<SYM>_M1_bidask_<YYYY>.csv.gz` | one-minute BID and ASK candles, one file per year (SAPSAN markets) |
| `scripts/` | download, decode, audit and export code |

Columns: `time_utc` (bar open, UTC), `bid_open, bid_high, bid_low, bid_close, bid_volume, ask_open, ask_high, ask_low, ask_close, ask_volume`.

Rules applied while building:
- Bars where both sides have zero volume (Dukascopy filler bars, mostly weekends/holidays) are dropped.
- Only bars present on both the BID and the ASK side are kept.
- A file the server refuses (HTTP 429) is retried, never saved as data; a server error body is rejected.
- HTTP 404 (no data for that period) is recorded as an empty raw file and listed by `duka_build.py`.

M1 coverage (BID and ASK, to 2026-10-30): XAUUSD from 2008-01-01; USDJPY from 2013-01-01; US100 and US500 from 2013-05-22; GER40 from 2013-09-30; EURUSD and GBPUSD from 2020-01-01.
Index CFDs (US100, US500, GER40) have no overnight bars (about 21:00-06:00 UTC) from 2015-05 to 2018-03, as served by Dukascopy.
No file was unavailable. The only weekdays with fewer than 200 bars are holidays (25–26 Dec, 1–2 Jan, 4 Jul for US indices).
No bar has the ask below the bid. Exports were checked against the decoded data: prices are identical.

Notes per market:
- US100 and US500: Dukascopy's data before 2013-05-22 is sparse (holes of 118 and 88 days) and has zero spread on
  every bar. It is kept in the CSV as served, but the backtests start at 2013-05-22 18:00 UTC (`USE_FROM` in `duka_audit.py`).
- AUDUSD: 86 hours (0.06%) where the ask opens below the bid; kept as served.

Dukascopy symbol codes: XAUUSD, USATECHIDXUSD (US100), USA500IDXUSD (US500), USA30IDXUSD (US30),
DEUIDXEUR (GER40), USDJPY, GBPJPY, AUDUSD, NZDUSD. Index prices are in index points, gold in USD.

To load in Python:
```python
import pandas as pd
df = pd.read_csv('H1/XAUUSD_H1_bidask.csv.gz', index_col='time_utc', parse_dates=True)
```
