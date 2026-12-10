"""Polite Dukascopy TICK downloader for one symbol (raw hourly .bi5, newest first). Same pacing/429 rules as duka_fetch.py.
URL: https://datafeed.dukascopy.com/datafeed/<CODE>/<YYYY>/<MM-1>/<DD>/<HH>h_ticks.bi5 -> raw_tick/<CODE>/<YYYYMMDDHH>.bi5
404 = no data (empty file). 429/error body = retried, never saved."""
import os, sys, time, collections, requests, pandas as pd
CODE = os.environ.get('CODE', 'XAUUSD'); D = os.environ.get('TICK_DIR', f'/home/claude/fxresearch/duka/raw_tick') + f'/{CODE}/'
FROM = os.environ.get('FROM', '2020-01-01'); TO = os.environ.get('TO', '2026-12-05')
os.makedirs(D, exist_ok=True)
hours = []
for h in pd.date_range(FROM, pd.Timestamp(TO) + pd.Timedelta(hours=23), freq='h')[::-1]:
    wd = h.dayofweek
    if wd == 5 or (wd == 6 and h.hour < 21) or (wd == 4 and h.hour > 21): continue
    hours.append(h)
if os.environ.get('OLDEST_FIRST'): hours = hours[::-1]
q = collections.deque((f'{D}{h:%Y%m%d%H}.bi5', f'https://datafeed.dukascopy.com/datafeed/{CODE}/{h.year}/{h.month-1:02d}/{h.day:02d}/{h.hour:02d}h_ticks.bi5') for h in hours)
q = collections.deque(j for j in q if not os.path.exists(j[0]))
S = requests.Session(); S.headers['User-Agent'] = 'curl/8.5.0'
tot = len(q); done = n429 = streak = 0; tries = collections.Counter(); t0 = last = time.time()
print(time.strftime('%H:%M'), tot, 'files', flush=True)
while q:
    fn, url = q.popleft()
    if os.path.exists(fn): continue
    try:
        r = S.get(url, timeout=(15, 60)); code = r.status_code
        if code == 200 and r.content and r.content[:3] != b'\x5d\x00\x00': code = 429
    except Exception: code = -1
    if code in (200, 404):
        open(fn, 'wb').write(r.content if code == 200 else b''); done += 1; streak = 0; time.sleep(0.15)
    else:
        S.close(); S = requests.Session(); S.headers['User-Agent'] = 'curl/8.5.0'
        tries[fn] += 1; n429 += code == 429; streak += 1
        if tries[fn] < 80: q.insert(min(len(q), 300), (fn, url))
        else: open(D + '../unavailable_ticks.log', 'a').write(f'{code} {url}\n')
        time.sleep(60 if streak >= 25 else (1.0 if code == 429 else 4))
        if streak >= 25: streak = 0
    if time.time() - last > 120 or not q:
        last = time.time(); el = (last - t0) / 60
        print(f'{time.strftime("%H:%M")} done {done}/{tot} ({done/max(el,1e-9):.0f}/min) 429s {n429} next {os.path.basename(q[0][0]) if q else "-"}', flush=True)
print('TICKS_DONE', flush=True)
