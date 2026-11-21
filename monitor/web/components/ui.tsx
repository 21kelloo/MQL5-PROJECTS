'use client';
import { useEffect, useRef, useState, type ReactNode } from 'react';
import Link from 'next/link';

export function usePoll<T>(url: string, ms = 5000) {
  const [data, setData] = useState<T | null>(null);
  const [err, setErr] = useState<string | null>(null);
  const [at, setAt] = useState<number>(0);
  const busy = useRef(false);
  useEffect(() => {
    let alive = true;
    const run = async () => {
      if (busy.current || document.hidden) return;
      busy.current = true;
      try {
        const r = await fetch(url, { cache: 'no-store' });
        if (r.status === 401) { window.location.href = '/login'; return; }
        if (!r.ok) throw new Error(`HTTP ${r.status}`);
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

export function TopBar({ active, at, err }: { active: 'overview' | 'strategies' | 'account'; at: number; err: string | null }) {
  const [, tick] = useState(0);
  useEffect(() => { const t = setInterval(() => tick(x => x + 1), 1000); return () => clearInterval(t); }, []);
  const fresh = at && Date.now() - at < 20000 && !err;
  return (
    <div className="topbar">
      <div className="brand"><span className="logo" /> Portfolio Monitor</div>
      <nav className="nav">
        <Link href="/" className={active === 'overview' ? 'on' : ''}>Overview</Link>
        <Link href="/strategies" className={active === 'strategies' ? 'on' : ''}>Strategies</Link>
      </nav>
      <div className="spacer" />
      <span className="live"><span className={`dot ${fresh ? '' : 'off'}`} />{err ? `offline (${err})` : at ? `live · updated ${ago(new Date(at).toISOString())}` : 'loading…'}</span>
      <form method="post" action="/api/logout"><button type="submit">Log out</button></form>
    </div>
  );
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
