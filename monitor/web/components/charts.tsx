'use client';
import { useMemo, useRef, useState } from 'react';

type Pt = { t: string; equity: number; balance: number };

// Equity (filled) + balance (line), hover tooltip. Pure SVG, scales to its container.
export function EquityChart({ data, height = 260, fmt }: { data: Pt[]; height?: number; fmt: (v: number) => string }) {
  const W = 1000, H = height, P = { l: 8, r: 8, t: 12, b: 22 };
  const ref = useRef<HTMLDivElement>(null);
  const [hover, setHover] = useState<number | null>(null);
  const geo = useMemo(() => {
    if (data.length < 2) return null;
    const vals = data.flatMap(d => [d.equity, d.balance]);
    let lo = Math.min(...vals), hi = Math.max(...vals);
    if (hi - lo < 1e-9) { hi += 1; lo -= 1; }
    const pad = (hi - lo) * 0.08; lo -= pad; hi += pad;
    const x = (i: number) => P.l + (i / (data.length - 1)) * (W - P.l - P.r);
    const y = (v: number) => P.t + (1 - (v - lo) / (hi - lo)) * (H - P.t - P.b);
    const line = (k: 'equity' | 'balance') => data.map((d, i) => `${i ? 'L' : 'M'}${x(i).toFixed(1)},${y(d[k]).toFixed(1)}`).join(' ');
    const eq = line('equity');
    const area = `${eq} L${x(data.length - 1).toFixed(1)},${H - P.b} L${x(0).toFixed(1)},${H - P.b} Z`;
    const ticks = [0, 0.25, 0.5, 0.75, 1].map(f => ({ v: lo + (hi - lo) * (1 - f), y: P.t + f * (H - P.t - P.b) }));
    return { x, y, eq, bal: line('balance'), area, ticks };
  }, [data, H]);
  if (!geo) return <div className="empty" style={{ height }}>Not enough data yet: the curve fills in as the reporter sends updates (one point a minute).</div>;
  const onMove = (e: React.MouseEvent) => {
    const r = ref.current!.getBoundingClientRect();
    const f = (e.clientX - r.left) / r.width;
    setHover(Math.max(0, Math.min(data.length - 1, Math.round(f * (data.length - 1)))));
  };
  const h = hover !== null ? data[hover] : null;
  return (
    <div ref={ref} style={{ position: 'relative' }} onMouseMove={onMove} onMouseLeave={() => setHover(null)}>
      <svg className="chart" viewBox={`0 0 ${W} ${H}`} preserveAspectRatio="none" style={{ height }}>
        <defs>
          <linearGradient id="eqfill" x1="0" x2="0" y1="0" y2="1">
            <stop offset="0%" stopColor="#8b7bff" stopOpacity=".45" />
            <stop offset="100%" stopColor="#29d3ff" stopOpacity="0" />
          </linearGradient>
          <linearGradient id="eqline" x1="0" x2="1" y1="0" y2="0">
            <stop offset="0%" stopColor="#8b7bff" /><stop offset="100%" stopColor="#29d3ff" />
          </linearGradient>
        </defs>
        {geo.ticks.map((t, i) => <line key={i} x1={0} x2={W} y1={t.y} y2={t.y} stroke="rgba(255,255,255,.06)" strokeDasharray="4 6" />)}
        <path d={geo.area} fill="url(#eqfill)" />
        <path d={geo.bal} fill="none" stroke="rgba(255,255,255,.35)" strokeWidth={1.4} strokeDasharray="5 5" vectorEffect="non-scaling-stroke" />
        <path d={geo.eq} fill="none" stroke="url(#eqline)" strokeWidth={2.4} vectorEffect="non-scaling-stroke" />
        {h ? <line x1={geo.x(hover!)} x2={geo.x(hover!)} y1={0} y2={H - 22} stroke="rgba(255,255,255,.25)" vectorEffect="non-scaling-stroke" /> : null}
      </svg>
      {geo.ticks.map((t, i) => <span key={i} className="faint" style={{ position: 'absolute', right: 6, top: `${(t.y / H) * 100}%`, fontSize: 11, transform: 'translateY(-110%)' }}>{fmt(t.v)}</span>)}
      {h ? (
        <div className="tip" style={{ left: `min(calc(${(hover! / (data.length - 1)) * 100}% + 10px), calc(100% - 190px))`, top: 8 }}>
          <div className="muted">{new Date(h.t).toLocaleString('en-GB', { day: '2-digit', month: 'short', hour: '2-digit', minute: '2-digit' })}</div>
          <div>Equity <b>{fmt(h.equity)}</b></div><div className="muted">Balance {fmt(h.balance)}</div>
        </div>
      ) : null}
    </div>
  );
}

export function DailyBars({ data, height = 140, fmt }: { data: { day: string; usd: number }[]; height?: number; fmt: (v: number) => string }) {
  const [hover, setHover] = useState<number | null>(null);
  const max = Math.max(1e-9, ...data.map(d => Math.abs(d.usd)));
  const W = 1000, H = height, mid = H / 2, bw = W / data.length;
  return (
    <div style={{ position: 'relative' }} onMouseLeave={() => setHover(null)}>
      <svg className="chart" viewBox={`0 0 ${W} ${H}`} preserveAspectRatio="none" style={{ height }}>
        <line x1={0} x2={W} y1={mid} y2={mid} stroke="rgba(255,255,255,.12)" />
        {data.map((d, i) => {
          const h = (Math.abs(d.usd) / max) * (mid - 6);
          return <rect key={i} x={i * bw + bw * 0.18} width={bw * 0.64} y={d.usd >= 0 ? mid - h : mid} height={Math.max(h, d.usd ? 1.5 : 0)} rx={3}
                       fill={d.usd >= 0 ? '#34e3a4' : '#ff6b8a'} opacity={hover === null || hover === i ? 0.9 : 0.45} onMouseEnter={() => setHover(i)} />;
        })}
      </svg>
      {hover !== null ? <div className="tip" style={{ left: `min(${(hover / data.length) * 100}%, calc(100% - 140px))`, top: 0 }}>{data[hover].day} · <b className={data[hover].usd >= 0 ? 'pos' : 'neg'}>{fmt(data[hover].usd)}</b></div> : null}
    </div>
  );
}

export function Spark({ values, width = 120, height = 32 }: { values: number[]; width?: number; height?: number }) {
  let c = 0; const cum = values.map(v => (c += v));
  const lo = Math.min(0, ...cum), hi = Math.max(0, ...cum), rng = hi - lo || 1;
  const pts = cum.map((v, i) => `${(i / Math.max(1, cum.length - 1)) * width},${height - ((v - lo) / rng) * (height - 4) - 2}`).join(' ');
  const last = cum[cum.length - 1] || 0;
  return (
    <svg width={width} height={height} viewBox={`0 0 ${width} ${height}`}>
      <line x1={0} x2={width} y1={height - ((0 - lo) / rng) * (height - 4) - 2} y2={height - ((0 - lo) / rng) * (height - 4) - 2} stroke="rgba(255,255,255,.12)" />
      <polyline points={pts} fill="none" stroke={last >= 0 ? '#34e3a4' : '#ff6b8a'} strokeWidth={1.8} />
    </svg>
  );
}

// ring gauge 0..100
export function Ring({ value, size = 64, label }: { value: number; size?: number; label?: string }) {
  const r = size / 2 - 6, C = 2 * Math.PI * r, v = Math.max(0, Math.min(100, value));
  const col = v >= 90 ? '#ff6b8a' : v >= 70 ? '#ffc65c' : '#34e3a4';
  return (
    <svg width={size} height={size}>
      <circle cx={size / 2} cy={size / 2} r={r} stroke="rgba(255,255,255,.1)" strokeWidth={6} fill="none" />
      <circle cx={size / 2} cy={size / 2} r={r} stroke={col} strokeWidth={6} fill="none" strokeDasharray={`${(v / 100) * C} ${C}`}
              strokeLinecap="round" transform={`rotate(-90 ${size / 2} ${size / 2})`} />
      <text x="50%" y="50%" dominantBaseline="central" textAnchor="middle" fill="#eaf0ff" fontSize={13} fontWeight={650}>{label ?? `${Math.round(v)}%`}</text>
    </svg>
  );
}
