"""Hand-worked cases for pine6am.run (1m bars, TF=1)."""
import pandas as pd, numpy as np, pine6am as P
def mk(rows):  # rows: (NY local 'YYYY-mm-dd HH:MM', o,h,l,c)
    idx = pd.DatetimeIndex([pd.Timestamp(r[0]) for r in rows]).tz_localize('America/New_York').tz_convert('UTC')
    return pd.DataFrame([r[1:] for r in rows], columns=['open','high','low','close'], index=idx)
# 1) long fills and hits TP on the same bar (path O,L,H,C because open is closer to low)
m = mk([('2024-03-05 05:59',99.5,99.6,99.4,99.5), ('2024-03-05 06:00',99.5,100,99,99.5),
        ('2024-03-05 06:01',99.5,101,99.4,100.8), ('2024-03-05 06:02',100.8,100.9,100.7,100.8)])
x,i = P.run(m,1,False); print(x[['dir','entry','exit','why']].values.tolist(), i)
assert x.values[:,2:6].tolist() == [[1,100.0,101.0,'tp']]
# 2) gap open above buy stop -> filled at open; then SL (opposite side 99) at next bar; short order cancelled by OCA
m = mk([('2024-03-05 05:00',99.5,99.5,99.5,99.5),('2024-03-05 06:00',99.5,100,99,99.5), ('2024-03-05 06:01',100.5,100.6,100.4,100.5),
        ('2024-03-05 06:02',100.5,100.5,98.5,98.6), ('2024-03-05 06:03',98.6,98.7,98.0,98.1)])
x,i = P.run(m,1,False); print(x[['dir','entry','exit','why']].values.tolist())
assert x.values[:,2:6].tolist() == [[1,100.5,99.0,'sl']]
# 3) no fill by midnight -> cancelled; next-day 06:00 range used
m = mk([('2024-03-05 05:00',99.5,99.5,99.5,99.5),('2024-03-05 06:00',99.5,100,99,99.5), ('2024-03-05 23:59',99.5,99.9,99.1,99.5),
        ('2024-03-06 00:00',99.5,99.6,99.4,99.5), ('2024-03-06 00:01',99.5,100.5,99.5,100.4)])
x,i = P.run(m,1,False); print(x.values.tolist()); assert len(x)==0
# 3b) but an order CAN fill on the first bar of the new day (cancel happens at that bar's close)
m = mk([('2024-03-05 05:00',99.5,99.5,99.5,99.5),('2024-03-05 06:00',99.5,100,99,99.5), ('2024-03-06 00:00',99.5,100.5,99.4,100.4), ('2024-03-06 00:01',100.4,101.2,100.3,101.1)])
x,i = P.run(m,1,False); print(x[['dir','entry','exit','why']].values.tolist()); assert x.values[:,2:6].tolist()==[[1,100.0,101.0,'tp']]
# 4) 5-minute bars aligned to 18:00 NY; 06:00 bar = 06:00..06:04
m = mk([('2024-03-05 05:00',99.5,99.5,99.5,99.5)]+[('2024-03-05 06:0%d'%k,99.5,100+0.1*k,99-0.1*k,99.5) for k in range(5)] + [('2024-03-05 06:05',99.5,100.5,99.5,100.5),('2024-03-05 06:06',100.5,101.0,100.5,101)])
b = P.resample(m,5); print(b[['open','high','low','close']]); 
x,i = P.run(m,5,False); print(x[['dir','entry','exit','why']].values.tolist())
# range 100.4/98.6 -> long at 100.4, TP 102.2 not reached -> open at end
assert x.values[:,2:6].tolist()==[[1,100.4,101.0,'end']]
# 5) DST: 06:00 NY in summer = 10:00 UTC, in winter = 11:00 UTC
for d in ('2024-07-10','2024-12-10'):
    m = mk([(d+' 05:59',1,1,1,1),(d+' 06:00',99.5,100,99,99.5),(d+' 06:01',99.5,100.2,99.5,100.1)])
    x,i = P.run(m,1,False); print(d, 'range bar UTC', m.index[1], x[['entry']].values.ravel())
print('ALL OK')
# 6) overnight long; next day's re-arm moves its exit (SL -> new low 100.2), short entry at 100.2 then TP 99.8
m = mk([('2024-03-05 05:00',99.5,99.5,99.5,99.5),('2024-03-05 06:00',99.5,100,99,99.5),('2024-03-05 06:01',99.9,100.3,99.8,100.3),
        ('2024-03-06 03:00',100.4,100.4,100.4,100.4),('2024-03-06 06:00',100.4,100.6,100.2,100.4),('2024-03-06 06:01',100.4,100.45,99.7,99.75)])
x,i = P.run(m,1,False); print(x[['dir','entry','exit','why']].values.tolist(), i)
assert [[a,round(b,6),round(c,6),d] for a,b,c,d in x.values[:,2:6].tolist()]==[[1,100.0,100.2,'sl'],[-1,100.2,99.8,'tp']] and i['exit_moved']==1
# 7) magnifier: 5m bar whose OHLC path says TP-first but the 1m path hits SL first
m = mk([('2024-03-05 05:00',99.5,99.5,99.5,99.5)]+[('2024-03-05 06:0%d'%k,99.5,100,99,99.5) for k in range(5)]+
       [('2024-03-05 06:05',100.0,100.2,99.6,99.7),('2024-03-05 06:06',99.7,99.8,98.9,99.0),('2024-03-05 06:07',99,101.2,99,101.1),('2024-03-05 06:10',101,101,101,101)])
for mg in (False, True):
    x,i = P.run(m,5,mg); print('magnify',mg, x[['dir','entry','exit','why']].values.tolist())
print('ALL OK 2')
