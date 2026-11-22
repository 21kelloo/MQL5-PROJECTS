// Deep per-account and whole-portfolio analysis, computed from the closed trades
// already assembled by lib/metrics. Pure functions: no database access, no I/O.
import type { Trade } from './metrics';
import { strategyName } from './strategies';

const DAY = 86400000;
const sum = (a: number[]) => a.reduce((x, y) => x + y, 0);
const mean = (a: number[]) => (a.length ? sum(a) / a.length : 0);
function stdev(a: number[]): number {
  if (a.length < 2) return 0;
  const m = mean(a);
  return Math.sqrt(sum(a.map(x => (x - m) ** 2)) / (a.length - 1));
}
const safeDiv = (a: number, b: number) => (b !== 0 ? a / b : null);

export interface Bucket {
  key: string; label: string; trades: number; net: number; wins: number; winRate: number; pf: number | null;
}

function bucket(key: string, label: string, ts: Trade[], v: (t: Trade) => number): Bucket {
  const vals = ts.map(v);
  const wins = vals.filter(x => x > 0), losses = vals.filter(x => x < 0);
  const gl = -sum(losses);
  return {
    key, label, trades: ts.length, net: sum(vals), wins: wins.length,
    winRate: ts.length ? (wins.length / ts.length) * 100 : 0,
    pf: gl > 0 ? sum(wins) / gl : wins.length ? null : 0,
  };
}

function groupBy(ts: Trade[], keyOf: (t: Trade) => string, labelOf: (k: string) => string, v: (t: Trade) => number): Bucket[] {
  const m = new Map<string, Trade[]>();
  for (const t of ts) {
    const k = keyOf(t);
    if (!m.has(k)) m.set(k, []);
    m.get(k)!.push(t);
  }
  return [...m.entries()].map(([k, arr]) => bucket(k, labelOf(k), arr, v));
}

const WEEKDAYS = ['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday'];

const R_BUCKETS: [string, number, number][] = [
  ['below -3R', -Infinity, -3], ['-3R to -2R', -3, -2], ['-2R to -1R', -2, -1], ['-1R to 0', -1, 0],
  ['0 to 1R', 0, 1], ['1R to 2R', 1, 2], ['2R to 3R', 2, 3], ['above 3R', 3, Infinity],
];

function rHistogram(rs: number[]) {
  return R_BUCKETS.map(([label, lo, hi]) => ({ bucket: label, n: rs.filter(x => x >= lo && x < hi).length }));
}

export interface DeepStats {
  trades: number; wins: number; losses: number; breakeven: number; winRate: number;
  grossProfit: number; grossLoss: number; net: number; pf: number | null;
  avgTrade: number; avgWin: number; avgLoss: number; payoff: number | null;
  best: number; worst: number; expectancy: number;
  maxDD: number; maxDDPct: number | null; recoveryFactor: number | null;
  sqn: number | null; kelly: number | null; sharpe: number | null; sortino: number | null; stdDev: number;
  rTrades: number; netR: number; avgR: number | null; bestR: number | null; worstR: number | null; stdDevR: number;
  maxWinStreak: number; maxLossStreak: number; currentStreak: number;
  avgDurationMin: number | null; avgWinDurationMin: number | null; avgLossDurationMin: number | null;
  firstTrade: string | null; lastTrade: string | null;
  tradingDays: number; tradesPerDay: number | null; tradesPerWeek: number | null;
  largestWinPct: number | null; largestLossPct: number | null;
  byWeekday: Bucket[]; byHour: Bucket[]; bySymbol: Bucket[]; byStrategy: Bucket[];
  byDirection: Bucket[]; byMonth: Bucket[]; rHistogram: { bucket: string; n: number }[];
  equityPeak: number; equityTrough: number;
}

/**
 * ts     closed trades inside the selected range
 * useUsd true for the portfolio (mixed currencies), false for one account (native currency)
 * ref    reference capital for percentage figures (account equity, or portfolio equity in USD)
 */
export function deepStats(ts: Trade[], useUsd = false, ref = 0): DeepStats {
  const v = (t: Trade) => (useUsd ? t.netUsd : t.net);
  const vals = ts.map(v);
  const wins = vals.filter(x => x > 0), losses = vals.filter(x => x < 0), flat = vals.filter(x => x === 0);
  const grossProfit = sum(wins), grossLoss = -sum(losses), net = sum(vals);

  // closed-trade equity curve, for drawdown, peak and trough
  let cum = 0, peak = 0, trough = 0, dd = 0;
  for (const x of vals) {
    cum += x;
    peak = Math.max(peak, cum);
    trough = Math.min(trough, cum);
    const d = peak - cum;
    if (d > dd) dd = d;
  }
  // Percentage is taken against reference capital, or failing that the final peak of
  // the closed-trade curve. Dividing by the RUNNING peak would compare the drawdown
  // with the profit booked so far, which is near zero on the first trades and yields
  // meaningless five-figure percentages.
  const ddBase = ref > 0 ? ref : peak;
  const ddPctWorst = ddBase > 0 ? (dd / ddBase) * 100 : 0;

  // win and loss streaks
  let maxWin = 0, maxLoss = 0, run = 0, cur = 0;
  for (const x of vals) {
    if (x > 0) { run = run > 0 ? run + 1 : 1; maxWin = Math.max(maxWin, run); }
    else if (x < 0) { run = run < 0 ? run - 1 : -1; maxLoss = Math.max(maxLoss, -run); }
    else run = 0;
    cur = run;
  }

  const rs = ts.map(t => t.R).filter((x): x is number => x !== null && Number.isFinite(x));
  const dur = (t: Trade) => (new Date(t.close!).getTime() - new Date(t.open).getTime()) / 60000;
  const durs = ts.filter(t => t.close).map(dur).filter(x => x >= 0);
  const winDurs = ts.filter(t => t.close && v(t) > 0).map(dur);
  const lossDurs = ts.filter(t => t.close && v(t) < 0).map(dur);

  // daily aggregation, for Sharpe and Sortino
  const byDay = new Map<string, number>();
  for (const t of ts) {
    const d = (t.close || t.open).slice(0, 10);
    byDay.set(d, (byDay.get(d) || 0) + v(t));
  }
  const daily = [...byDay.values()];
  const sd = stdev(daily), dmean = mean(daily);
  const downside = daily.filter(x => x < 0);
  const dsDev = downside.length ? Math.sqrt(sum(downside.map(x => x ** 2)) / downside.length) : 0;

  const sdAll = stdev(vals);
  const winRate = ts.length ? (wins.length / ts.length) * 100 : 0;
  const avgWin = wins.length ? grossProfit / wins.length : 0;
  const avgLoss = losses.length ? -grossLoss / losses.length : 0;
  const payoff = avgLoss !== 0 ? Math.abs(avgWin / avgLoss) : null;
  const p = winRate / 100;

  const times = ts.map(t => t.close || t.open).sort();
  const firstTrade = times[0] ?? null, lastTrade = times[times.length - 1] ?? null;
  const spanDays = firstTrade && lastTrade
    ? Math.max(1, Math.round((new Date(lastTrade).getTime() - new Date(firstTrade).getTime()) / DAY) + 1)
    : 0;

  return {
    trades: ts.length, wins: wins.length, losses: losses.length, breakeven: flat.length, winRate,
    grossProfit, grossLoss, net,
    pf: grossLoss > 0 ? grossProfit / grossLoss : grossProfit > 0 ? null : 0,
    avgTrade: mean(vals), avgWin, avgLoss, payoff,
    best: vals.length ? Math.max(...vals) : 0,
    worst: vals.length ? Math.min(...vals) : 0,
    expectancy: mean(vals),
    maxDD: dd, maxDDPct: ddPctWorst || null, recoveryFactor: safeDiv(net, dd),
    // Van Tharp System Quality Number, trade count capped at 100 as he recommends
    sqn: sdAll > 0 && ts.length > 1 ? (Math.sqrt(Math.min(ts.length, 100)) * mean(vals)) / sdAll : null,
    kelly: payoff ? (p - (1 - p) / payoff) * 100 : null,
    sharpe: sd > 0 ? (dmean / sd) * Math.sqrt(252) : null,
    sortino: dsDev > 0 ? (dmean / dsDev) * Math.sqrt(252) : null,
    stdDev: sdAll,
    rTrades: rs.length, netR: sum(rs), avgR: rs.length ? mean(rs) : null,
    bestR: rs.length ? Math.max(...rs) : null,
    worstR: rs.length ? Math.min(...rs) : null,
    stdDevR: stdev(rs),
    maxWinStreak: maxWin, maxLossStreak: maxLoss, currentStreak: cur,
    avgDurationMin: durs.length ? mean(durs) : null,
    avgWinDurationMin: winDurs.length ? mean(winDurs) : null,
    avgLossDurationMin: lossDurs.length ? mean(lossDurs) : null,
    firstTrade, lastTrade,
    tradingDays: byDay.size,
    tradesPerDay: byDay.size ? ts.length / byDay.size : null,
    tradesPerWeek: spanDays ? (ts.length / spanDays) * 7 : null,
    largestWinPct: ref > 0 && vals.length ? (Math.max(...vals, 0) / ref) * 100 : null,
    largestLossPct: ref > 0 && vals.length ? (Math.min(...vals, 0) / ref) * 100 : null,
    byWeekday: Array.from({ length: 7 }, (_, i) =>
      bucket(String(i), WEEKDAYS[i], ts.filter(t => new Date(t.close || t.open).getUTCDay() === i), v)),
    byHour: Array.from({ length: 24 }, (_, h) =>
      bucket(String(h), String(h).padStart(2, '0') + ':00', ts.filter(t => new Date(t.open).getUTCHours() === h), v)),
    bySymbol: groupBy(ts, t => t.symbol || '?', k => k, v).sort((a, b) => b.net - a.net),
    byStrategy: groupBy(ts, t => t.tag || '?', k => strategyName(k), v).sort((a, b) => b.net - a.net),
    byDirection: [
      bucket('long', 'Long', ts.filter(t => t.dir > 0), v),
      bucket('short', 'Short', ts.filter(t => t.dir < 0), v),
    ],
    byMonth: groupBy(ts, t => (t.close || t.open).slice(0, 7), k => k, v).sort((a, b) => a.key.localeCompare(b.key)),
    rHistogram: rHistogram(rs),
    equityPeak: peak, equityTrough: trough,
  };
}
