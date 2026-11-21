import { NextResponse } from 'next/server';
import { q, num } from '@/lib/db';
import { loadAccounts, loadTrades, equityCurve, stats, alertsFor, strategyTable, dailyPnl, periodNet, propStatus } from '@/lib/metrics';
import { tagOf, strategyName } from '@/lib/strategies';

export const runtime = 'nodejs';
export const dynamic = 'force-dynamic';

export async function GET() {
  const accounts = await loadAccounts();
  const { trades, cash } = await loadTrades();
  const positions = await q('SELECT * FROM positions');
  const orders = await q('SELECT account_id, count(*) AS n FROM orders GROUP BY account_id');
  const now = new Date(); const DAY = 86400000;
  const dayStart = Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate());
  const weekStart = dayStart - ((now.getUTCDay() + 6) % 7) * DAY;
  const monthStart = Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), 1);
  const rate = new Map(accounts.map(a => [a.id, a.usdRate]));

  const accRows = accounts.map(a => {
    const ts = trades.filter(t => t.account_id === a.id && t.closed);
    const ps = positions.filter(p => p.account_id === a.id);
    const openRisk = ps.reduce((s, p) => s + num(p.risk), 0);
    const today = a.dayStartEquity > 0 ? a.equity - a.dayStartEquity : periodNet(ts, dayStart, false);
    const deposits = cash.filter(c => c.account_id === a.id).reduce((s, c) => s + c.amount, 0);
    const online = !!a.lastSeen && Date.now() - new Date(a.lastSeen).getTime() < 3 * 60000;
    return {
      ...a, online, today, todayPct: a.dayStartEquity > 0 ? (today / a.dayStartEquity) * 100 : 0,
      openRisk, openRiskPct: a.equity > 0 ? (openRisk / a.equity) * 100 : 0, positions: ps.length,
      orders: num(orders.find(o => o.account_id === a.id)?.n), prop: { ...a.prop, status: propStatus(a) },
      stats: stats(ts, false), deposits, month: periodNet(ts, monthStart, false),
      balanceUsd: a.balance * a.usdRate, equityUsd: a.equity * a.usdRate,
    };
  });
  const closed = trades.filter(t => t.closed);
  const totals = {
    accounts: accounts.length, online: accRows.filter(a => a.online).length,
    balanceUsd: accRows.reduce((s, a) => s + a.balanceUsd, 0), equityUsd: accRows.reduce((s, a) => s + a.equityUsd, 0),
    floatingUsd: accounts.reduce((s, a) => s + a.floating * a.usdRate, 0),
    todayUsd: accRows.reduce((s, a) => s + a.today * a.usdRate, 0),
    weekUsd: periodNet(closed, weekStart), monthUsd: periodNet(closed, monthStart), allUsd: closed.reduce((s, t) => s + t.netUsd, 0),
    depositsUsd: cash.reduce((s, c) => s + c.amount * (rate.get(c.account_id) || 1), 0),
    openRiskUsd: accRows.reduce((s, a) => s + a.openRisk * a.usdRate, 0), positions: positions.length,
    orders: accRows.reduce((s, a) => s + a.orders, 0),
  };
  const recent = [...closed].reverse().slice(0, 20).map(t => ({ ...t, account: accounts.find(a => a.id === t.account_id)?.label, currency: accounts.find(a => a.id === t.account_id)?.currency }));
  const openPos = positions.map(p => {
    const tag = tagOf(p.comment, num(p.magic)); const a = accounts.find(x => x.id === p.account_id);
    return { account: a?.label, currency: a?.currency, symbol: p.symbol, type: num(p.type), volume: num(p.volume), price_open: num(p.price_open),
             sl: num(p.sl), tp: num(p.tp), price_current: num(p.price_current), profit: num(p.profit) + num(p.swap),
             profitUsd: (num(p.profit) + num(p.swap)) * (a?.usdRate || 1), risk: num(p.risk), strategy: strategyName(tag), time_open: p.time_open };
  });
  return NextResponse.json({
    generatedAt: new Date().toISOString(), totals, stats: stats(closed), curve: await equityCurve(undefined, 30),
    daily: dailyPnl(closed, 30), accounts: accRows, strategies: strategyTable(trades, accounts),
    alerts: alertsFor(accounts, trades, positions), recent, positions: openPos,
  });
}
