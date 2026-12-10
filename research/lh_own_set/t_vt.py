import time, sys; import lh_tick as L
t0=time.time(); r=L.run(sys.argv[1], sys.argv[2], src='vantage', vt_shift_ms=L.ny7_shift); tr=r['trades']
print(f'{time.time()-t0:.0f}s trades {len(tr)} final ${r["final"]:,.0f} maxDD {r["maxDD_eq_pct"]}% slip {r["fill_slip_mean"]}/{r["fill_slip_p95"]}', tr.why.value_counts().to_dict(), 'sumR', round(tr.R.sum(),1))
