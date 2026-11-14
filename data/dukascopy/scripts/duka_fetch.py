"""Unified, polite Dukascopy downloader (hourly + M1, BID and ASK) with adaptive pacing.
Only downloads raw .bi5 files (decoding/assembly: duka_build.py). Resumable: existing files are skipped.
- hourly: https://datafeed.dukascopy.com/datafeed/<CODE>/<YYYY>/<MM-1>/<SIDE>_candles_hour_1.bi5  -> raw/<CODE>_<YYYY>_<MM>_<SIDE>.bi5
- M1:     https://datafeed.dukascopy.com/datafeed/<CODE>/<YYYY>/<MM-1>/<DD>/<SIDE>_candles_min_1.bi5 -> raw_m1/<CODE>/<YYYYMMDD>_<SIDE>.bi5
HTTP 404 = no data (empty file written). HTTP 429 = rate limited: the job goes to the back of the queue and the
pacing slows down; a file still refused after 10 tries spread over the run (while other files download) is logged as
unavailable (empty file + unavailable log), never silently filled."""
import os, sys, time, json, collections, requests, pandas as pd
D = '/home/claude/fxresearch/duka/'
H1 = {'AUDUSD': ('AUDUSD', '2003-08'), 'NZDUSD': ('NZDUSD', '2003-08'), 'GBPJPY': ('GBPJPY', '2003-08'),
      'XAUUSD': ('XAUUSD', '2003-05'), 'US100': ('USATECHIDXUSD', '2011-09'), 'US30': ('USA30IDXUSD', '2013-09'),
      'GER40': ('DEUIDXEUR', '2013-09'), 'US500': ('USA500IDXUSD', '2011-09'), 'USDJPY': ('USDJPY', '2003-08'),
      'EURUSD': ('EURUSD', '2003-08'), 'GBPUSD': ('GBPUSD', '2003-08')}
M1 = os.environ.get('M1_SYMS', 'XAUUSD,US100,USDJPY,GER40,US500').split(',')   # SAPSAN markets by default
M1_START = os.environ.get('M1_FROM', '2020-01-01'); END_DAY = os.environ.get('END_DAY', '2026-10-31'); END_MONTH = END_DAY[:7]

def jobs():
    q = []
    for sym, (code, st) in ({} if os.environ.get('M1_ONLY') else H1).items():
        for p in pd.period_range(st, END_MONTH, freq='M'):
            for side in ('BID', 'ASK'):
                q.append((sym, 'H1', f'{D}raw/{code}_{p.year}_{p.month:02d}_{side}.bi5',
                          f'https://datafeed.dukascopy.com/datafeed/{code}/{p.year}/{p.month-1:02d}/{side}_candles_hour_1.bi5'))
    days = [d for d in pd.date_range(M1_START, END_DAY, freq='D') if d.dayofweek != 5][::-1]   # newest first
    for sym in M1: os.makedirs(f'{D}raw_m1/{H1[sym][0]}', exist_ok=True)
    for d in days:                                      # every market for a day, then the day before: anytime-usable
        for sym in M1:
            code = H1[sym][0]
            for side in ('BID', 'ASK'):
                q.append((sym, 'M1', f'{D}raw_m1/{code}/{d:%Y%m%d}_{side}.bi5',
                          f'https://datafeed.dukascopy.com/datafeed/{code}/{d.year}/{d.month-1:02d}/{d.day:02d}/{side}_candles_min_1.bi5'))
    return q

def new_session():
    S = requests.Session(); S.headers['User-Agent'] = 'curl/8.5.0'; return S


def main():
    js = jobs()
    if os.environ.get('OLDEST_FIRST'): js = [j for j in js if j[1] == 'M1'][::-1]   # 2nd worker: walks up from 2020
    if os.environ.get('FROM_DAY'):    # 3rd worker: M1 only, newest-first starting at this day (YYYYMMDD)
        js = [j for j in js if j[1] == 'M1' and os.path.basename(j[2])[:8] <= os.environ['FROM_DAY']]
    q = collections.deque(j for j in js if not os.path.exists(j[2]))
    total = len(q); tries = collections.Counter(); done = 0; n429 = 0; nerr = 0; streak = 0; given_up = []
    S = new_session()
    t0 = time.time(); last = t0
    print(f'{time.strftime("%H:%M")} {total} files to fetch (keep-alive; new connection after a 429/reset)', flush=True)
    while q:
        sym, tf, fn, url = q.popleft()
        if os.path.exists(fn): continue          # another worker already fetched it
        try:
            r = S.get(url, timeout=(15, 60)); code = r.status_code
            if code == 200 and r.content and r.content[:3] != b'\x5d\x00\x00': code = 429   # error body sent as 200: never save it
        except Exception:
            code = -1; nerr += 1
        if code not in (200, 404):          # rate limited or reset: drop this connection, next request opens a new one
            S.close(); S = new_session()
        if code in (200, 404):
            open(fn, 'wb').write(r.content if code == 200 else b'')
            done += 1; streak = 0
            time.sleep(0.3)
        else:
            tries[fn] += 1
            if code == 429: n429 += 1; streak += 1
            if tries[fn] >= 80:          # never written: stays missing and is reported, never silently filled
                given_up.append(url); open(D + 'unavailable_fetch.log', 'a').write(f'{code} {url}\n')
            elif code == 429: q.insert(min(len(q), 300), (sym, tf, fn, url))   # retry soon, not after the whole queue
            else: q.appendleft((sym, tf, fn, url))
            time.sleep(60 if streak >= 25 else (1.0 if code == 429 else 4))
            if streak >= 25: streak = 0
        if time.time() - last > 300 or not q:
            last = time.time(); el = (last - t0) / 60
            left = collections.Counter(f'{j[0]}_{j[1]}' for j in q)
            m1q = [os.path.basename(j[2])[:8] for j in q if j[1] == 'M1']
            print(f'{time.strftime("%H:%M")} done {done}/{total} ({done/max(el,1e-9):.1f}/min, 429s {n429}, conn errors {nerr}) '
                  f'left {dict(left)} M1 next day {m1q[0] if m1q else "-"}', flush=True)
    print('FETCH_DONE', 'gave up on', len(given_up), flush=True)

if __name__ == '__main__':
    main()
