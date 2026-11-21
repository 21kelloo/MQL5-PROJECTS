import { NextResponse } from 'next/server';
import { q, num } from '@/lib/db';
import { loadAccounts, loadTrades, equityCurve, stats, alertsFor, strategyTable, dailyPnl, propStatus, periodNet } from '@/lib/metrics';
import { tagOf, strategyName } from '@/lib/strategies';

export const runtime = 'nodejs';
export const dynamic = 'force-dynamic';

export async function GET(_req: Request, { params }: { params: { id: string } }) {
  const id = parseInt(params.id, 10);
  const accounts = await loadAccounts();
  const a = accounts.find(x => x.id === id);
  if (!a) return NextResponse.json({ error: 'not found' }, { status: 404 });
  const { trades, cash } = await loadTrades(id);
  const positions = await q('SELECT * FROM positions WHERE account_id=$1 ORDER BY time_open', [id]);
  const orders = await q('SELECT * FROM orders WHERE account_id=$1 ORDER BY time_setup', [id]);
  const closed = trades.filter(t => t.closed);
  const DAY = 86400000; const now = Date.now();
  const nm = (c: any, m: any) => strategyName(tagOf(c, num(m)));
  return NextResponse.json({
    generatedAt: new Date().toISOString(),
    account: { ...a, online: !!a.lastSeen && now - new Date(a.lastSeen).getTime() < 3 * 60000, propStatus: propStatus(a),
               today: a.dayStartEquity > 0 ? a.equity - a.dayStartEquity : 0,
               deposits: cash.reduce((s, c) => s + c.amount, 0), openRisk: positions.reduce((s, p) => s + num(p.risk), 0) },
    stats: stats(closed, false), stats30: stats(closed.filter(t => now - new Date(t.close!).getTime() < 30 * DAY), false),
    week: periodNet(closed, now - 7 * DAY, false), month: periodNet(closed, now - 30 * DAY, false),
    curve: await equityCurve(id, 90), daily: dailyPnl(closed, 30),
    positions: positions.map(p => ({ ticket: num(p.ticket), symbol: p.symbol, type: num(p.type), volume: num(p.volume), price_open: num(p.price_open),
      sl: num(p.sl), tp: num(p.tp), price_current: num(p.price_current), profit: num(p.profit) + num(p.swap), risk: num(p.risk),
      strategy: nm(p.comment, p.magic), time_open: p.time_open })),
    orders: orders.map(o => ({ ticket: num(o.ticket), symbol: o.symbol, type: num(o.type), volume: num(o.volume), price: num(o.price),
      sl: num(o.sl), tp: num(o.tp), strategy: nm(o.comment, o.magic), time_setup: o.time_setup })),
    trades: [...closed].reverse().slice(0, 300),
    strategies: strategyTable(trades, accounts),
    alerts: alertsFor([a], trades, positions),
  });
}
