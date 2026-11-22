// All dashboard numbers are computed here from the raw tables.
import { q, num } from './db';
import { tagOf, strategyName, riskOf, MANUAL_REASONS } from './strategies';

export interface Trade {
  account_id: number; position_id: number; symbol: string; dir: 1 | -1; tag: string; strategy: string;
  open: string; close: string | null; volume: number; entry: number; exit: number; net: number; netUsd: number;
  risk: number; R: number | null; manualOpen: boolean; manualClose: boolean; closed: boolean;
}
export interface Stats {
  trades: number; wins: number; winRate: number; pf: number | null; net: number; netUsd: number;
  avgWin: number; avgLoss: number; expectancy: number; netR: number; avgR: number | null; maxDD: number;
  best: number; worst: number;
}
export interface Alert { level: 'danger' | 'warn' | 'info'; account: string; text: string; time?: string; }

const DAY = 86400000;
const isTrade = (t: number) => t === 0 || t === 1;           // DEAL_TYPE_BUY / SELL

export function stats(ts: Trade[], useUsd = true): Stats {
  const v = ts.map(t => (useUsd ? t.netUsd : t.net));
  const wins = v.filter(x => x > 0), losses = v.filter(x => x <= 0);
  const gw = wins.reduce((a, b) => a + b, 0), gl = -losses.reduce((a, b) => a + b, 0);
  const net = v.reduce((a, b) => a + b, 0);
  let peak = 0, cum = 0, dd = 0;
  for (const x of v) { cum += x; peak = Math.max(peak, cum); dd = Math.max(dd, peak - cum); }
  const rs = ts.map(t => t.R).filter((x): x is number => x !== null);
  return {
    trades: v.length, wins: wins.length, winRate: v.length ? (wins.length / v.length) * 100 : 0,
    pf: gl > 0 ? gw / gl : gw > 0 ? null : 0, net, netUsd: ts.reduce((a, t) => a + t.netUsd, 0),
    avgWin: wins.length ? gw / wins.length : 0, avgLoss: losses.length ? -gl / losses.length : 0,
    expectancy: v.length ? net / v.length : 0, netR: rs.reduce((a, b) => a + b, 0), avgR: rs.length ? rs.reduce((a, b) => a + b, 0) / rs.length : null,
    maxDD: dd, best: v.length ? Math.max(...v) : 0, worst: v.length ? Math.min(...v) : 0,
  };
}

export async function loadAccounts() {
  const rows = await q('SELECT * FROM accounts ORDER BY COALESCE(label, name), login');
  return rows.map(r => ({
    id: r.id as number, login: num(r.login), server: r.server as string, name: r.name as string, label: (r.label || r.name || String(r.login)) as string,
    group: r.grp as string, company: r.company as string, currency: r.currency as string, usdRate: num(r.usd_rate) || 1,
    leverage: num(r.leverage), isReal: !!r.is_real, balance: num(r.balance), equity: num(r.equity), margin: num(r.margin),
    freeMargin: num(r.free_margin), floating: num(r.floating), dayStartBalance: num(r.day_start_balance),
    dayStartEquity: num(r.day_start_equity), serverTime: r.server_time as string, eaVersion: r.ea_version as string,
    prop: { start: num(r.prop_start_balance), dailyPct: num(r.prop_daily_loss_pct), maxDDPct: num(r.prop_max_dd_pct),
            trailing: !!r.prop_dd_trailing, targetPct: num(r.prop_target_pct) },
    peakEquity: num(r.peak_equity), lastSeen: r.last_seen ? new Date(r.last_seen).toISOString() : null,
  }));
}
export type Account = Awaited<ReturnType<typeof loadAccounts>>[number];

export async function loadTrades(accountId?: number, sinceISO?: string): Promise<{ trades: Trade[]; cash: { account_id: number; time: string; amount: number }[] }> {
  const since = sinceISO ?? new Date(Date.now() - 400 * DAY).toISOString();
  const rows = await q(`SELECT d.*, a.usd_rate FROM deals d JOIN accounts a ON a.id=d.account_id
                        WHERE d.time >= $1 ${accountId ? 'AND d.account_id=$2' : ''} ORDER BY d.time, d.ticket`,
    accountId ? [since, accountId] : [since]);
  const pos = new Map<string, any>(); const cash: { account_id: number; time: string; amount: number }[] = [];
  for (const d of rows) {
    const type = num(d.type), entry = num(d.entry), rate = num(d.usd_rate) || 1;
    const amt = num(d.profit) + num(d.commission) + num(d.swap) + num(d.fee);
    if (type === 2) { cash.push({ account_id: d.account_id, time: new Date(d.time).toISOString(), amount: num(d.profit) }); continue; }
    if (!isTrade(type)) continue;
    const key = `${d.account_id}:${num(d.position_id)}`;
    let p = pos.get(key);
    if (!p) {
      p = { account_id: d.account_id, position_id: num(d.position_id), symbol: d.symbol, dir: 1, tag: '', comment: '', open: null, close: null,
            vin: 0, vout: 0, pin: 0, pout: 0, net: 0, rate, risk: 0, manualOpen: false, manualClose: false, magic: num(d.magic) };
      pos.set(key, p);
    }
    p.net += amt;
    const reason = num(d.reason);
    if (entry === 0) {                                          // DEAL_ENTRY_IN
      if (!p.open) { p.open = new Date(d.time).toISOString(); p.dir = type === 0 ? 1 : -1; p.comment = d.comment; p.magic = num(d.magic);
                     p.tag = tagOf(d.comment, num(d.magic), reason); p.risk = riskOf(d.comment); p.manualOpen = MANUAL_REASONS.has(reason); }
      p.pin += num(d.price) * num(d.volume); p.vin += num(d.volume);
    } else {                                                    // OUT / INOUT / OUT_BY
      p.pout += num(d.price) * num(d.volume); p.vout += num(d.volume); p.close = new Date(d.time).toISOString();
      if (MANUAL_REASONS.has(reason)) p.manualClose = true;
    }
  }
  const trades: Trade[] = [];
  for (const p of pos.values()) {
    if (!p.open) continue;                                      // exit deal of a position opened before the window
    const closed = p.vout >= p.vin - 1e-9;
    trades.push({
      account_id: p.account_id, position_id: p.position_id, symbol: p.symbol, dir: p.dir, tag: p.tag, strategy: strategyName(p.tag),
      open: p.open, close: closed ? p.close : null, volume: p.vin, entry: p.vin ? p.pin / p.vin : 0, exit: p.vout ? p.pout / p.vout : 0,
      net: p.net, netUsd: p.net * p.rate, risk: p.risk, R: p.risk > 0 && closed ? p.net / p.risk : null,
      manualOpen: p.manualOpen, manualClose: p.manualClose, closed,
    });
  }
  trades.sort((a, b) => (a.close || a.open).localeCompare(b.close || b.open));
  return { trades, cash };
}

/**
 * Equity curve, accounts forward-filled and summed.
 * usd=true  converts every account with its usd_rate (needed for the mixed-currency portfolio).
 * usd=false leaves the figures in the account's own currency - only meaningful for a single account.
 * Buckets switch from hourly to daily past ~120 days so a long range stays a sane payload size.
 */
export async function equityCurve(accountId?: number, fromISO?: string, toISO?: string, usd = true) {
  const since = fromISO ?? new Date(Date.now() - 30 * DAY).toISOString();
  const until = toISO ?? new Date(Date.now() + 60000).toISOString();
  const params: any[] = [since, until];
  if (accountId) params.push(accountId);
  const rows = await q(`SELECT e.account_id, e.t, e.balance, e.equity, a.usd_rate FROM equity_points e JOIN accounts a ON a.id=e.account_id
                        WHERE e.t >= $1 AND e.t < $2 ${accountId ? 'AND e.account_id=$3' : ''} ORDER BY e.t`, params);
  const spanDays = (Date.parse(until) - Date.parse(since)) / DAY;
  const H = spanDays > 120 ? DAY : 3600000;
  const buckets = new Map<number, Map<number, { b: number; e: number }>>();
  for (const r of rows) {
    const h = Math.floor(new Date(r.t).getTime() / H) * H, rate = usd ? (num(r.usd_rate) || 1) : 1;
    if (!buckets.has(h)) buckets.set(h, new Map());
    buckets.get(h)!.set(r.account_id, { b: num(r.balance) * rate, e: num(r.equity) * rate });
  }
  const keys = [...buckets.keys()].sort((a, b) => a - b); const lastBy = new Map<number, { b: number; e: number }>();
  return keys.map(k => {
    for (const [id, v] of buckets.get(k)!) lastBy.set(id, v);
    let b = 0, e = 0; for (const v of lastBy.values()) { b += v.b; e += v.e; }
    return { t: new Date(k).toISOString(), balance: b, equity: e };
  });
}

export function propStatus(a: Account) {
  if (!(a.prop.start > 0)) return null;
  const dayRef = Math.max(a.dayStartBalance || 0, a.dayStartEquity || 0) || a.balance;
  const dailyLimit = a.prop.dailyPct > 0 ? a.prop.start * a.prop.dailyPct / 100 : 0;
  const dailyUsed = Math.max(0, dayRef - a.equity);
  const base = a.prop.trailing ? Math.max(a.prop.start, a.peakEquity) : a.prop.start;
  const floor = a.prop.maxDDPct > 0 ? base - a.prop.start * a.prop.maxDDPct / 100 : 0;
  const ddLimit = a.prop.start * a.prop.maxDDPct / 100;
  const target = a.prop.targetPct > 0 ? a.prop.start * a.prop.targetPct / 100 : 0;
  return {
    dailyLimit, dailyUsed, dailyUsedPct: dailyLimit ? (dailyUsed / dailyLimit) * 100 : 0,
    floor, roomToFloor: a.equity - floor, ddUsedPct: ddLimit ? Math.max(0, (base - a.equity) / ddLimit) * 100 : 0,
    target, progressPct: target ? ((a.balance - a.prop.start) / target) * 100 : 0,
  };
}

export function alertsFor(accounts: Account[], trades: Trade[], positions: any[]): Alert[] {
  const out: Alert[] = []; const now = Date.now();
  const byId = new Map(accounts.map(a => [a.id, a]));
  const wd = new Date().getUTCDay();
  for (const a of accounts) {
    const age = a.lastSeen ? (now - new Date(a.lastSeen).getTime()) / 60000 : 1e9;
    if (age > 3 && wd !== 0 && wd !== 6) out.push({ level: age > 30 ? 'danger' : 'warn', account: a.label, text: `No update for ${age > 1e8 ? 'ever' : Math.round(age) + ' min'}: terminal, VPS or internet down?`, time: a.lastSeen || undefined });
    const ps = propStatus(a);
    if (ps) {
      if (ps.dailyUsedPct >= 70) out.push({ level: ps.dailyUsedPct >= 90 ? 'danger' : 'warn', account: a.label, text: `Daily loss ${ps.dailyUsedPct.toFixed(0)}% of the prop limit used` });
      if (ps.ddUsedPct >= 60) out.push({ level: ps.ddUsedPct >= 85 ? 'danger' : 'warn', account: a.label, text: `Max drawdown ${ps.ddUsedPct.toFixed(0)}% of the prop limit used` });
      if (ps.target > 0 && ps.progressPct >= 100) out.push({ level: 'info', account: a.label, text: 'Profit target reached' });
    }
  }
  const recent = trades.filter(t => now - new Date(t.close || t.open).getTime() < 7 * DAY);
  for (const t of recent) {
    const a = byId.get(t.account_id); if (!a) continue;
    if (t.manualOpen) out.push({ level: 'warn', account: a.label, text: `Manual trade: ${t.dir > 0 ? 'buy' : 'sell'} ${t.volume} ${t.symbol}${t.closed ? `, ${t.net.toFixed(2)} ${a.currency}` : ' (open)'}`, time: t.open });
    else if (t.manualClose) out.push({ level: 'warn', account: a.label, text: `${t.strategy} position closed by hand: ${t.net.toFixed(2)} ${a.currency}`, time: t.close || undefined });
    if (t.closed && t.R !== null && t.R < -1.5) out.push({ level: 'warn', account: a.label, text: `${t.strategy} lost ${(-t.R).toFixed(1)}x its planned risk (minimum lot or slippage?)`, time: t.close || undefined });
  }
  for (const p of positions) {
    const a = byId.get(p.account_id); if (!a) continue;
    if (!(num(p.sl) > 0)) out.push({ level: 'warn', account: a.label, text: `Open ${p.symbol} position #${p.ticket} has no stop loss` });
  }
  // accounts in the same group should take the same signals
  const groups = new Map<string, Account[]>();
  for (const a of accounts) if (a.group) { if (!groups.has(a.group)) groups.set(a.group, []); groups.get(a.group)!.push(a); }
  for (const [, accs] of groups) {
    if (accs.length < 2) continue;
    const ids = new Set(accs.map(a => a.id));
    const sig = trades.filter(t => ids.has(t.account_id) && !t.manualOpen && now - new Date(t.open).getTime() < 3 * DAY && now - new Date(t.open).getTime() > 2 * 3600000);
    const active = (id: number, tag: string) => trades.some(t => t.account_id === id && t.tag === tag && now - new Date(t.open).getTime() < 21 * DAY);
    const missed = new Map<string, { acc: string; strat: string; n: number; last: string; others: Set<string> }>();
    for (const t of sig) for (const b of accs) {
      if (b.id === t.account_id || !active(b.id, t.tag)) continue;
      const hit = trades.some(u => u.account_id === b.id && u.tag === t.tag && Math.abs(new Date(u.open).getTime() - new Date(t.open).getTime()) < 90 * 60000);
      if (hit) continue;
      const k = `${b.id}|${t.tag}|${t.open.slice(0, 13)}`;                 // one entry per signal hour
      if (!missed.has(k)) missed.set(k, { acc: b.label, strat: t.strategy, n: 0, last: t.open, others: new Set() });
      const m = missed.get(k)!; m.n = 1; m.others.add(byId.get(t.account_id)?.label || '?');
    }
    const agg = new Map<string, { acc: string; strat: string; n: number; last: string; others: Set<string> }>();
    for (const m of missed.values()) {
      const k = `${m.acc}|${m.strat}`;
      if (!agg.has(k)) agg.set(k, { ...m, n: 0, others: new Set() });
      const g2 = agg.get(k)!; g2.n += 1; if (m.last > g2.last) g2.last = m.last; m.others.forEach(o => g2.others.add(o));
    }
    for (const m of agg.values())
      out.push({ level: 'info', account: m.acc, time: m.last,
        text: `Missed ${m.n} ${m.strat} signal${m.n > 1 ? 's' : ''} in 3 days that ${[...m.others].join(', ')} took (risk cap, min lot or rejected order?)` });
  }
  const rank = { danger: 0, warn: 1, info: 2 };
  return out.sort((x, y) => rank[x.level] - rank[y.level] || (y.time || '').localeCompare(x.time || '')).slice(0, 80);
}

export function strategyTable(trades: Trade[], accounts: Account[]) {
  const closed = trades.filter(t => t.closed);
  const by = new Map<string, Trade[]>();
  for (const t of closed) { if (!by.has(t.tag)) by.set(t.tag, []); by.get(t.tag)!.push(t); }
  const now = Date.now(); const lbl = new Map(accounts.map(a => [a.id, a.label]));
  return [...by.entries()].map(([tag, ts]) => {
    const s = stats(ts); const s30 = stats(ts.filter(t => now - new Date(t.close!).getTime() < 30 * DAY));
    const daily: number[] = Array(30).fill(0);
    for (const t of ts) { const d = Math.floor((now - new Date(t.close!).getTime()) / DAY); if (d < 30) daily[29 - d] += t.netUsd; }
    const accs = new Map<number, number>(); for (const t of ts) accs.set(t.account_id, (accs.get(t.account_id) || 0) + t.netUsd);
    return { tag, name: strategyName(tag), ...s, last30: s30.netUsd, last30R: s30.netR, daily,
             accounts: [...accs.entries()].map(([id, v]) => ({ label: lbl.get(id) || String(id), netUsd: v })),
             lastTrade: ts[ts.length - 1].close };
  }).sort((a, b) => b.netUsd - a.netUsd);
}

export function dailyPnl(trades: Trade[], days = 30) {
  const now = Date.now(); const start = Math.floor(now / DAY) * DAY - (days - 1) * DAY;
  const arr = Array.from({ length: days }, (_, i) => ({ day: new Date(start + i * DAY).toISOString().slice(0, 10), usd: 0 }));
  for (const t of trades) if (t.closed) { const i = Math.floor((new Date(t.close!).getTime() - start) / DAY); if (i >= 0 && i < days) arr[i].usd += t.netUsd; }
  return arr;
}

export function periodNet(trades: Trade[], sinceMs: number, usd = true) {
  return trades.filter(t => t.closed && new Date(t.close!).getTime() >= sinceMs).reduce((a, t) => a + (usd ? t.netUsd : t.net), 0);
}

// Daily P&L bars across an explicit window. Collapses to weekly or monthly buckets
// on long ranges so "all time" does not return thousands of bars.
export function dailyPnlRange(trades: Trade[], from: number, to: number, usd = true) {
  // "All time" starts at the epoch, which would otherwise seed a bucket for every
  // month since 1970. Pull the start forward to the first trade instead.
  const closed = trades.filter(t => t.closed && t.close);
  if (closed.length) {
    const earliest = Math.min(...closed.map(t => new Date(t.close!).getTime()));
    if (from < earliest - 31 * DAY) from = Math.floor(earliest / DAY) * DAY;
  } else if (to - from > 400 * DAY) {
    from = to - 30 * DAY;
  }
  const span = Math.max(1, (to - from) / DAY);
  const step = span <= 70 ? 'day' : span <= 400 ? 'week' : 'month';
  const keyOf = (ms: number) => {
    const d = new Date(ms);
    if (step === 'day') return d.toISOString().slice(0, 10);
    if (step === 'month') return d.toISOString().slice(0, 7);
    const wk = new Date(Date.UTC(d.getUTCFullYear(), d.getUTCMonth(), d.getUTCDate() - ((d.getUTCDay() + 6) % 7)));
    return wk.toISOString().slice(0, 10);
  };
  const buckets = new Map<string, number>();
  // seed the whole window so gaps render as zero bars rather than disappearing
  const startDay = Math.floor(from / DAY) * DAY;
  for (let ms = startDay; ms < to; ms += DAY) buckets.set(keyOf(ms), buckets.get(keyOf(ms)) || 0);
  for (const t of trades) {
    if (!t.closed || !t.close) continue;
    const ms = new Date(t.close).getTime();
    if (ms < from || ms >= to) continue;
    const k = keyOf(ms);
    buckets.set(k, (buckets.get(k) || 0) + (usd ? t.netUsd : t.net));
  }
  return [...buckets.entries()].sort((a, b) => a[0].localeCompare(b[0])).map(([day, usdVal]) => ({ day, usd: usdVal, step }));
}

// Closed trades inside a window, oldest first.
export function inRange(trades: Trade[], from: number, to: number): Trade[] {
  return trades.filter(t => {
    if (!t.closed || !t.close) return false;
    const ms = new Date(t.close).getTime();
    return ms >= from && ms < to;
  });
}
