"""Read the Positions table of an MT5 'Trade History Report' (HTML) into a pickle for live_vs_bt.py.
Usage: python3 parse_report.py REPORT.html OUT.pkl"""
import re, sys, pandas as pd
t = open(sys.argv[1], encoding='utf-8', errors='replace').read()
if '\x00' in t[:200]: t = open(sys.argv[1], encoding='utf-16', errors='replace').read()
cells = lambda r: [re.sub(r'<[^>]+>', '', c).replace('&nbsp;', ' ').strip() for c in re.findall(r'<t[dh][^>]*>(.*?)</t[dh]>', r, flags=re.S)]
rows, sec = [], None
for r in re.findall(r'<tr[^>]*>(.*?)</tr>', t, flags=re.S):
    c = cells(r)
    if len(c) == 1 and c[0] in ('Positions', 'Orders', 'Deals'): sec = c[0]; continue
    if sec == 'Positions' and len(c) == 14 and re.match(r'\d{4}\.\d\d\.\d\d', c[0]): rows.append(c)
p = pd.DataFrame(rows, columns=['open', 'pos', 'sym', 'type', 'comment', 'vol', 'price', 'sl', 'tp', 'close', 'cprice', 'comm', 'swap', 'profit'])
num = lambda s: pd.to_numeric(s.str.replace(' ', '').str.replace('\xa0', ''), errors='coerce')
for c in ['vol', 'price', 'sl', 'tp', 'cprice', 'comm', 'swap', 'profit']: p[c] = num(p[c])
for c in ('open', 'close'): p[c] = pd.to_datetime(p[c], format='%Y.%m.%d %H:%M:%S')
p.to_pickle(sys.argv[2]); print(len(p), 'positions', p.open.min(), '->', p.close.max())
