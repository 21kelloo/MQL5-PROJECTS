"""Read-only: export XAUUSD+ ticks from the user's running MT5 terminal (Vantage raw), month by month -> npz.
Never sends orders. Times returned by MT5 are kept as given (time_msc); the UTC offset is checked separately."""
import sys, time, datetime as dt, numpy as np, MetaTrader5 as mt5
SYM, OUT = 'XAUUSD+', 'D:/duka_cache/vantage_ticks'
assert mt5.initialize(path=r"C:\Program Files\MetaTrader 5\terminal64.exe"), mt5.last_error()
assert not mt5.terminal_info().trade_allowed, 'Algo Trading is ON - refusing to continue'
mt5.symbol_select(SYM, True)
Y0, Y1 = (int(sys.argv[1]), int(sys.argv[2])) if len(sys.argv) > 2 else (2026, 2026)
months = [(y, m) for y in range(Y0, Y1 + 1) for m in range(1, 13) if (y, m) >= (2024, 6)]   # Vantage keeps ticks from 2024-06-11
for y, m in months:
    a = dt.datetime(y, m, 1, tzinfo=dt.timezone.utc); b = dt.datetime(y + (m == 12), m % 12 + 1, 1, tzinfo=dt.timezone.utc)
    if a > dt.datetime(2026, 12, 9, tzinfo=dt.timezone.utc): break
    t0 = time.time(); x = None
    for attempt in range(5):
        x = mt5.copy_ticks_range(SYM, a, b, mt5.COPY_TICKS_ALL)
        if x is not None and len(x): break
        time.sleep(10)
    if x is None or not len(x): print(f'{y}-{m:02d}: NO TICKS {mt5.last_error()}', flush=True); continue
    np.savez(f'{OUT}/{SYM}_{y}{m:02d}.npz', t=x['time_msc'].astype(np.int64), b=np.round(x['bid'] * 100).astype(np.int32),
             a=np.round(x['ask'] * 100).astype(np.int32), f=x['flags'].astype(np.int32))
    sp = (x['ask'] - x['bid']) / 0.01
    print(f'{y}-{m:02d}: {len(x):,} ticks  first {dt.datetime.utcfromtimestamp(x["time_msc"][0]/1000)}  last {dt.datetime.utcfromtimestamp(x["time_msc"][-1]/1000)}  '
          f'spread median {np.median(sp):.0f} p95 {np.percentile(sp,95):.0f} pts  ({time.time()-t0:.0f}s)', flush=True)
mt5.shutdown(); print('EXPORT_DONE', flush=True)
