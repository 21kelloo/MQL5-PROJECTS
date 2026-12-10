"""Build one self-contained HTML report from the research folders' results (charts embedded)."""
import json, base64, os, sys, html, datetime
R = os.path.abspath(os.path.join(os.path.dirname(__file__), '..'))
img = lambda p: f'<img src="data:image/png;base64,{base64.b64encode(open(p, "rb").read()).decode()}">' if os.path.exists(p) else '<p><i>chart missing</i></p>'
J = lambda p: json.load(open(p, encoding='utf-8'))
COLS = [('trades', 'Trades'), ('netR', 'Net R'), ('win', 'Win %'), ('PF', 'Profit factor'), ('avgR', 'Avg R'), ('medR', 'Median R'),
        ('maxDD_R', 'Max DD (R)'), ('ret_pct', 'Return % @1%'), ('maxDD_pct', 'Max DD % @1%'), ('lose_streak', 'Losing streak'),
        ('no_new_high_days', 'Days w/o new high'), ('spells_over_60d', 'Spells >60 d'), ('without_best5pct', 'Net R w/o best 5%')]


def cls(k, v):
    try: v = float(v)
    except: return ''
    if k in ('netR', 'avgR', 'ret_pct', 'without_best5pct'): return 'pos' if v > 0 else 'neg'
    if k == 'PF': return 'pos' if v > 1.1 else ('neg' if v < 1 else 'mid')
    if k == 'no_new_high_days': return 'neg' if v > 60 else 'pos'
    return ''


def table(block, title):
    h = f'<h4>{html.escape(title)}</h4><table><tr><th>Window</th>' + ''.join(f'<th>{c}</th>' for _, c in COLS) + '</tr>'
    for w, m in block.items():
        if not isinstance(m, dict) or 'trades' not in m: continue
        h += f'<tr><td>{w}</td>' + ''.join(f'<td class="{cls(k, m.get(k))}">{m.get(k, "")}</td>' for k, _ in COLS) + '</tr>'
    return h + '</table>'


def boots(block, title):
    h = f'<h4>{html.escape(title)}</h4><table><tr><th>Window</th><th>Trade bootstrap R (5/50/95%)</th><th>% paths positive</th><th>Day bootstrap R (5/50/95%)</th><th>% paths positive</th><th>Drawdown from 2,000 shuffles R (5/50/95%)</th></tr>'
    f = lambda d: f"{d['p5']} / <b>{d['p50']}</b> / {d['p95']}"
    for w, m in block.items():
        b = m.get('boot') if isinstance(m, dict) else None
        if b: h += f"<tr><td>{w}</td><td>{f(b['trade_boot_R'])}</td><td>{b['trade_boot_pos']}</td><td>{f(b['day_boot_R'])}</td><td>{b['day_boot_pos']}</td><td>{f(b['shuffle_maxDD_R'])}</td></tr>"
    return h + '</table>'


def kv(d, title):
    rows = ''.join(f'<tr><td>{w}</td>' + ''.join(f'<td>{v}</td>' for v in x.values()) + '</tr>' for w, x in d.items())
    hdr = ''.join(f'<th>{k}</th>' for k in next(iter(d.values())).keys())
    return f'<h4>{html.escape(title)}</h4><table><tr><th>Window</th>{hdr}</tr>{rows}</table>'


CSS = """body{font-family:Segoe UI,Arial,sans-serif;max-width:1180px;margin:24px auto;padding:0 16px;color:#1c1c1c;background:#fafafa}
h1{font-size:26px} h2{margin-top:44px;border-bottom:3px solid #222;padding-bottom:6px} h3{margin-top:28px} h4{margin:18px 0 6px}
table{border-collapse:collapse;font-size:12.5px;margin:6px 0 14px;background:#fff} td,th{border:1px solid #ddd;padding:4px 7px;text-align:right}
th{background:#f0f0f0} td:first-child,th:first-child{text-align:left} .pos{color:#08752d;font-weight:600} .neg{color:#b3261e;font-weight:600} .mid{color:#a26b00}
img{max-width:100%;border:1px solid #ddd;margin:8px 0;background:#fff} .verdict{padding:12px 16px;border-radius:6px;font-size:15px;margin:12px 0}
.fail{background:#fde8e7;border-left:6px solid #b3261e} .pass{background:#e6f4ea;border-left:6px solid #08752d} .note{background:#fff7e0;border-left:6px solid #e0a800;padding:10px 14px;margin:10px 0}
.small{font-size:12px;color:#555} ul{margin-top:4px}"""


def build(sections, out, title):
    body = ''.join(sections)
    page = f'<!DOCTYPE html><html><head><meta charset="utf-8"><title>{title}</title><style>{CSS}</style></head><body><h1>{title}</h1>' \
           f'<p class="small">Generated {datetime.datetime.now():%Y-%m-%d %H:%M} on this PC from the research folders in 21kelloo/MQL5-PROJECTS. ' \
           f'Data: Dukascopy bid/ask candles (not MT5/Vantage/Tickmill). R = initial risk of a trade. Not financial advice.</p>{body}</body></html>'
    open(out, 'w', encoding='utf-8').write(page); return out


TABCSS = """.tabs{position:sticky;top:0;background:#fafafa;padding:10px 0;border-bottom:2px solid #222;z-index:5;display:flex;gap:8px;flex-wrap:wrap}
.tabs a{padding:8px 16px;border:1px solid #bbb;border-radius:6px 6px 0 0;text-decoration:none;color:#222;background:#eee;font-weight:600}
.tabs a.on{background:#222;color:#fff;border-color:#222} .page{display:none} .page.on{display:block}"""


def build_pages(pages, out, title, note=''):
    """pages: list of (page_id, tab_label, [sections]). One HTML file, one tab per page; pages never share content."""
    nav = ''.join(f'<a href="#{pid}" data-p="{pid}">{html.escape(lab)}</a>' for pid, lab, _ in pages)
    body = ''.join(f'<div class="page" id="{pid}">{"".join(secs)}</div>' for pid, _, secs in pages)
    js = """<script>function show(){var h=location.hash.slice(1),ps=document.querySelectorAll('.page');if(!document.getElementById(h))h=ps[0].id;
ps.forEach(function(p){p.classList.toggle('on',p.id==h)});document.querySelectorAll('.tabs a').forEach(function(a){a.classList.toggle('on',a.dataset.p==h)});window.scrollTo(0,0)}
window.addEventListener('hashchange',show);show();</script>"""
    page = f'<!DOCTYPE html><html><head><meta charset="utf-8"><title>{title}</title><style>{CSS}{TABCSS}</style></head><body><h1>{title}</h1>' \
           f'<p class="small">Generated {datetime.datetime.now():%Y-%m-%d %H:%M} on this PC from the research folders in 21kelloo/MQL5-PROJECTS. {note} ' \
           f'R = initial risk of a trade. Not financial advice.</p><nav class="tabs">{nav}</nav>{body}{js}</body></html>'
    open(out, 'w', encoding='utf-8').write(page); return out
