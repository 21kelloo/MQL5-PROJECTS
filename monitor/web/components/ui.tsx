'use client';
import { useEffect, useRef, useState, type ReactNode } from 'react';
import Link from 'next/link';
import { Brand } from './brand';

/**
 * How often the dashboard refreshes.
 *
 * This was 5s, which is what got the hosting blocked for fair-use: a 45 KB payload
 * every 5 seconds is ~0.8 GB/day per open tab, and every one of those requests
 * re-read the whole deals table. 15s is still live for watching a portfolio, and
 * combined with the ETag below an unchanged refresh now costs nothing at all.
 */
export const POLL_MS = 15000;

export function usePoll<T>(url: string, ms = POLL_MS) {
  const [data, setData] = useState<T | null>(null);
  const [err, setErr] = useState<string | null>(null);
  const [at, setAt] = useState<number>(0);
  const busy = useRef(false);
  const etag = useRef<string | null>(null);
  useEffect(() => {
    etag.current = null;                    // different URL, different entity
  }, [url]);
  useEffect(() => {
    if (!url) return;                       // range not read from the URL yet
    let alive = true;
    const run = async () => {
      if (busy.current || document.hidden) return;
      busy.current = true;
      try {
        // cache:'no-store' stops the browser revalidating on its own, so the
        // conditional header is sent explicitly instead.
        const headers: Record<string, string> = {};
        if (etag.current) headers['If-None-Match'] = etag.current;
        const r = await fetch(url, { cache: 'no-store', headers });
        if (r.status === 304) {             // nothing changed: no body transferred
          if (alive) { setErr(null); setAt(Date.now()); }
          return;
        }
        // Public pages are open now, so a 401 is only meaningful for the admin APIs.
        if (r.status === 401) {
          if (url.startsWith('/api/admin')) { window.location.href = '/login'; return; }
          throw new Error('unauthorized');
        }
        if (!r.ok) throw new Error(`HTTP ${r.status}`);
        etag.current = r.headers.get('etag');
        const j = await r.json();
        if (alive) { setData(j); setErr(null); setAt(Date.now()); }
      } catch (e: any) { if (alive) setErr(e.message || 'error'); }
      finally { busy.current = false; }
    };
    run(); const t = setInterval(run, ms);
    const vis = () => { if (!document.hidden) run(); };
    document.addEventListener('visibilitychange', vis);
    return () => { alive = false; clearInterval(t); document.removeEventListener('visibilitychange', vis); };
  }, [url, ms]);
  return { data, err, at };
}

export const usd = (v: number, d = 2) =>
  (v < 0 ? '-$' : '$') + Math.abs(v || 0).toLocaleString('en-US', { minimumFractionDigits: d, maximumFractionDigits: d });
export const money = (v: number, cur?: string, d = 2) => {
  if (cur === 'USD') return usd(v, d);
  return `${(v || 0).toLocaleString('en-US', { minimumFractionDigits: d, maximumFractionDigits: d })} ${cur || ''}`.trim();
};
export const signed = (s: string, v: number) => (v > 0 ? '+' + s : s);
export const pct = (v: number, d = 2) => `${v > 0 ? '+' : ''}${(v || 0).toFixed(d)}%`;
export const cls = (v: number) => (v > 0 ? 'pos' : v < 0 ? 'neg' : 'muted');
export const ago = (iso?: string | null) => {
  if (!iso) return 'never';
  const s = (Date.now() - new Date(iso).getTime()) / 1000;
  if (s < 60) return `${Math.max(0, Math.round(s))}s ago`;
  if (s < 3600) return `${Math.round(s / 60)} min ago`;
  if (s < 86400) return `${Math.round(s / 3600)} h ago`;
  return `${Math.round(s / 86400)} d ago`;
};
export const dt = (iso?: string | null) => (iso ? new Date(iso).toLocaleString('en-GB', { day: '2-digit', month: 'short', hour: '2-digit', minute: '2-digit' }) : '');
export const pf = (v: number | null) => (v === null ? '∞' : v.toFixed(2));

export function Glass({ title, right, children, style, className = '' }: { title?: string; right?: ReactNode; children: ReactNode; style?: any; className?: string }) {
  return (
    <div className={`glass ${className}`} style={style}>
      {title || right ? <div className="row between" style={{ marginBottom: 12 }}>{title ? <h3 style={{ margin: 0 }}>{title}</h3> : <span />}{right}</div> : null}
      {children}
    </div>
  );
}

export function Kpi({ label, value, sub, tone }: { label: string; value: ReactNode; sub?: ReactNode; tone?: string }) {
  return (
    <div className="glass kpi">
      <div className="label">{label}</div>
      <div className={`v ${tone || ''}`}>{value}</div>
      {sub ? <div className="s">{sub}</div> : null}
    </div>
  );
}

export function Progress({ value, tone }: { value: number; tone?: 'ok' | 'w' | 'd' }) {
  const t = tone || (value >= 90 ? 'd' : value >= 70 ? 'w' : 'ok');
  return <div className={`bar ${t === 'ok' ? '' : t}`}><i style={{ width: `${Math.max(0, Math.min(100, value))}%` }} /></div>;
}

export function TopBar({ active, at, err, isAdmin, headline }:
  { active: 'overview' | 'strategies' | 'account' | 'admin'; at: number; err: string | null; isAdmin?: boolean; headline?: string }) {
  const [, tick] = useState(0);
  useEffect(() => { const t = setInterval(() => tick(x => x + 1), 1000); return () => clearInterval(t); }, []);
  const fresh = at && Date.now() - at < 20000 && !err;
  return (
    <div className="topbar">
      <Brand headline={headline} />
      <nav className="nav">
        <Link href="/" className={active === 'overview' ? 'on' : ''}>Overview</Link>
        <Link href="/strategies" className={active === 'strategies' ? 'on' : ''}>Strategies</Link>
        {isAdmin ? <Link href="/admin" className={active === 'admin' ? 'on' : ''}>Admin</Link> : null}
      </nav>
      <div className="spacer" />
      <span className="live"><span className={`dot ${fresh ? '' : 'off'}`} />{err ? `offline (${err})` : at ? `live · updated ${ago(new Date(at).toISOString())}` : 'loading…'}</span>
      {isAdmin
        ? <form method="post" action="/api/logout"><button type="submit">Log out</button></form>
        : <Link href="/login" className="btn" style={{ textDecoration: 'none' }}>Admin</Link>}
    </div>
  );
}

// ---- masked values -------------------------------------------------------------

// A money figure the admin has not published. Renders as a neutral dash rather than
// a zero, so a hidden number is never mistaken for a real one.
export const HIDDEN = '—';
export const nmoney = (v: number | null | undefined, cur?: string, d = 2) =>
  v === null || v === undefined ? HIDDEN : money(v, cur, d);
export const nusd = (v: number | null | undefined, d = 2) =>
  v === null || v === undefined ? HIDDEN : usd(v, d);
export const nnum = (v: number | null | undefined, d = 2, suffix = '') =>
  v === null || v === undefined || !Number.isFinite(v) ? HIDDEN : v.toFixed(d) + suffix;
export const ncls = (v: number | null | undefined) => (v === null || v === undefined ? 'muted' : cls(v));

export const dur = (min: number | null | undefined) => {
  if (min === null || min === undefined || !Number.isFinite(min)) return HIDDEN;
  if (min < 60) return `${Math.round(min)} min`;
  if (min < 1440) return `${(min / 60).toFixed(1)} h`;
  return `${(min / 1440).toFixed(1)} d`;
};

// ---- date range ----------------------------------------------------------------

export interface RangeState { key: string; from: string; to: string; }

const RANGES: { key: string; label: string }[] = [
  { key: 'today', label: 'Today' }, { key: 'week', label: 'Week' }, { key: 'month', label: 'Month' },
  { key: 'quarter', label: 'Quarter' }, { key: 'year', label: 'Year' }, { key: 'all', label: 'All' },
];

/**
 * Range lives in the URL so any view can be bookmarked or shared, but it is read
 * from window.location rather than useSearchParams: these pages are client
 * components, and useSearchParams would force a Suspense boundary at build time.
 */
export function useRangeQuery(initial = 'month') {
  const [st, setSt] = useState<RangeState>({ key: initial, from: '', to: '' });
  const [ready, setReady] = useState(false);
  useEffect(() => {
    const sp = new URLSearchParams(window.location.search);
    setSt({ key: sp.get('range') || initial, from: sp.get('from') || '', to: sp.get('to') || '' });
    setReady(true);
  }, [initial]);

  const query = st.key === 'custom' && st.from && st.to
    ? `range=custom&from=${st.from}&to=${st.to}`
    : `range=${st.key === 'custom' ? initial : st.key}`;

  const set = (next: Partial<RangeState>) => {
    const merged = { ...st, ...next };
    setSt(merged);
    const q = merged.key === 'custom' && merged.from && merged.to
      ? `range=custom&from=${merged.from}&to=${merged.to}` : `range=${merged.key}`;
    try { window.history.replaceState(null, '', `${window.location.pathname}?${q}`); } catch {}
  };
  return { st, set, query, ready };
}

export function PeriodBar({ st, set, right }: { st: RangeState; set: (n: Partial<RangeState>) => void; right?: ReactNode }) {
  const today = new Date().toISOString().slice(0, 10);
  return (
    <div className="periodbar">
      <div className="segs">
        {RANGES.map(r => (
          <button key={r.key} type="button" className={`seg ${st.key === r.key ? 'on' : ''}`}
            onClick={() => set({ key: r.key })}>{r.label}</button>
        ))}
        <button type="button" className={`seg ${st.key === 'custom' ? 'on' : ''}`}
          onClick={() => set({ key: 'custom', from: st.from || today, to: st.to || today })}>Custom</button>
      </div>
      {st.key === 'custom' ? (
        <div className="row dates">
          <label className="sub">From <input type="date" max={today} value={st.from} onChange={e => set({ from: e.target.value })} /></label>
          <label className="sub">To <input type="date" max={today} value={st.to} onChange={e => set({ to: e.target.value })} /></label>
        </div>
      ) : null}
      <div className="spacer" />
      {right}
    </div>
  );
}

// ---- statistics display --------------------------------------------------------

export function StatList({ rows }: { rows: [string, ReactNode, string?][] }) {
  return (
    <div className="stack">
      {rows.map(([k, v, tone], i) => (
        <div className="row between statrow" key={i}>
          <span className="sub">{k}</span>
          <b className={tone || ''}>{v}</b>
        </div>
      ))}
    </div>
  );
}

export interface BucketRow { key: string; label: string; trades: number; net: number | null; winRate: number; pf: number | null; }

export function BucketTable({ rows, cur, showMoney, labelHead = 'Group', max = 0 }:
  { rows: BucketRow[]; cur?: string; showMoney: boolean; labelHead?: string; max?: number }) {
  const shown = rows.filter(r => r.trades > 0);
  if (!shown.length) return <div className="empty">No trades in this period.</div>;
  const peak = Math.max(1, ...shown.map(r => Math.abs(r.net ?? 0)));
  const list = max ? shown.slice(0, max) : shown;
  return (
    <div className="scroll"><table>
      <thead><tr><th>{labelHead}</th><th className="r">Trades</th><th className="r">Win %</th><th className="r">PF</th><th className="r">Net</th><th style={{ width: 110 }}></th></tr></thead>
      <tbody>{list.map(r => (
        <tr key={r.key}>
          <td>{r.label}</td>
          <td className="r">{r.trades}</td>
          <td className="r">{r.winRate.toFixed(0)}</td>
          <td className="r">{pf(r.pf)}</td>
          <td className={`r ${ncls(r.net)}`}>{nmoney(r.net, cur, 0)}</td>
          <td>{showMoney && r.net !== null
            ? <div className="minibar"><i className={r.net >= 0 ? 'up' : 'dn'} style={{ width: `${(Math.abs(r.net) / peak) * 100}%` }} /></div>
            : null}</td>
        </tr>
      ))}</tbody>
    </table></div>
  );
}

export function Notice({ children, tone = 'info' }: { children: ReactNode; tone?: 'info' | 'warn' }) {
  return <div className={`notice ${tone}`}>{children}</div>;
}

export function Alerts({ alerts }: { alerts: { level: string; account: string; text: string; time?: string }[] }) {
  if (!alerts?.length) return <div className="empty">All clear: no warnings.</div>;
  return (
    <div className="tall">
      {alerts.map((a, i) => (
        <div key={i} className={`alert ${a.level}`}>
          <span className="lv" />
          <div><div>{a.text}</div><div className="who">{a.account}{a.time ? ` · ${dt(a.time)}` : ''}</div></div>
        </div>
      ))}
    </div>
  );
}
