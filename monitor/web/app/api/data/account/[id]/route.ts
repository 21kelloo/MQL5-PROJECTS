import { NextResponse } from 'next/server';
import { q, num } from '@/lib/db';
import { loadAccounts, loadTrades, equityCurve, alertsFor, dailyPnlRange, propStatus, periodNet, inRange } from '@/lib/metrics';
import { deepStats } from '@/lib/deepstats';
import { tagOf, strategyName } from '@/lib/strategies';
import { rangeFromSearch, loadSince } from '@/lib/range';
import { isAdminReq } from '@/lib/auth';
import { memo, DEFAULT_TTL_MS, timeBucket, jsonWithEtag } from '@/lib/cache';
import { viewCtx, isVisible, flagsFor, labelFor, maskStats, maskCurve, maskBars, publicChrome } from '@/lib/view';

export const runtime = 'nodejs';
export const dynamic = 'force-dynamic';

export async function GET(req: Request, { params }: { params: { id: string } }) {
  const id = parseInt(params.id, 10);
  const sp = new URL(req.url).searchParams;
  const range = rangeFromSearch(sp);
  const isAdmin = await isAdminReq(req);
  const ctx = await viewCtx(isAdmin);
  const chrome = publicChrome(ctx);

  if (!chrome.publicEnabled && !isAdmin) {
    return NextResponse.json({ offline: true, chrome, isAdmin: false }, { status: 200 });
  }

  const all = await memo(`accounts|${timeBucket()}`, DEFAULT_TTL_MS, loadAccounts);
  const a = all.find(x => x.id === id);
  // An account the visitor may not see is a 404, not a 403: a 403 would confirm it exists.
  if (!a || !isVisible(ctx, id)) return NextResponse.json({ error: 'not found' }, { status: 404 });

  const toKey = range.key === 'custom' ? range.toISO : 'now';
  const cacheKey = `acc|${id}|${range.key}|${range.fromISO}|${toKey}|${isAdmin}|${timeBucket()}`;
  const payload = await memo(cacheKey, DEFAULT_TTL_MS, async () => {

  const flags = flagsFor(ctx, id);
  const show = flags.showMoney;
  const index = all.filter(x => isVisible(ctx, x.id)).findIndex(x => x.id === id);

  const [loaded, positions, orders, rawCurve] = await Promise.all([
    loadTrades(id, loadSince(range)),
    q('SELECT * FROM positions WHERE account_id=$1 ORDER BY time_open', [id]),
    q('SELECT * FROM orders WHERE account_id=$1 ORDER BY time_setup', [id]),
    equityCurve(id, range.fromISO, range.toISO, false),
  ]);
  const { trades, cash } = loaded;

  const DAY = 86400000, now = Date.now();
  const dayStart = Date.UTC(new Date().getUTCFullYear(), new Date().getUTCMonth(), new Date().getUTCDate());
  const closedInRange = inRange(trades, range.from, range.to);
  const openRisk = positions.reduce((s, p) => s + num(p.risk), 0);
  const today = a.dayStartEquity > 0 ? a.equity - a.dayStartEquity : periodNet(closedInRange, dayStart, false);
  const M = (v: number) => (show ? v : null);
  const nm = (c: any, m: any) => strategyName(tagOf(c, num(m)));

  // every money figure below is in the account's OWN currency - no USC to USD conversion
  const ds = deepStats(closedInRange, false, a.equity);

  return {
    generatedAt: new Date().toISOString(),
    isAdmin, chrome,
    range: { key: range.key, label: range.label, fromISO: range.fromISO, toISO: range.toISO },
    account: {
      id: a.id,
      label: labelFor(ctx, a, index < 0 ? 0 : index),
      currency: a.currency,
      isReal: a.isReal,
      online: !!a.lastSeen && now - new Date(a.lastSeen).getTime() < 3 * 60000,
      lastSeen: a.lastSeen,
      login: flags.showBroker ? a.login : null,
      server: flags.showBroker ? a.server : null,
      company: flags.showBroker ? a.company : null,
      leverage: flags.showBroker ? a.leverage : null,
      group: flags.showBroker ? a.group : null,
      eaVersion: isAdmin ? a.eaVersion : null,
      usdRate: show ? a.usdRate : null,
      equity: M(a.equity), balance: M(a.balance), margin: M(a.margin), freeMargin: M(a.freeMargin),
      floating: M(a.floating), dayStartEquity: M(a.dayStartEquity),
      today: M(today),
      todayPct: a.dayStartEquity > 0 ? (today / a.dayStartEquity) * 100 : 0,
      equityUsd: show ? a.equity * a.usdRate : null,
      openRisk: M(openRisk),
      openRiskPct: a.equity > 0 ? (openRisk / a.equity) * 100 : 0,
      deposits: M(cash.reduce((s, c) => s + c.amount, 0)),
      propStatus: flags.showProp ? propStatus(a) : null,
      showMoney: show,
      showHistory: flags.showHistory,
      showPositions: flags.showPositions,
    },
    stats: maskStats(ds, show),
    curve: maskCurve(rawCurve, show),
    daily: maskBars(dailyPnlRange(closedInRange, range.from, Math.min(range.to, now + DAY), false), show),
    positions: flags.showPositions ? positions.map(p => ({
      ticket: num(p.ticket), symbol: p.symbol, type: num(p.type), volume: num(p.volume),
      price_open: num(p.price_open), sl: num(p.sl), tp: num(p.tp), price_current: num(p.price_current),
      profit: M(num(p.profit) + num(p.swap)), risk: M(num(p.risk)),
      strategy: nm(p.comment, p.magic), time_open: p.time_open,
    })) : [],
    orders: flags.showPositions ? orders.map(o => ({
      ticket: num(o.ticket), symbol: o.symbol, type: num(o.type), volume: num(o.volume),
      price: num(o.price), sl: num(o.sl), tp: num(o.tp), strategy: nm(o.comment, o.magic), time_setup: o.time_setup,
    })) : [],
    trades: flags.showHistory ? [...closedInRange].reverse().slice(0, 200).map(t => ({
      position_id: t.position_id, open: t.open, close: t.close, strategy: t.strategy, symbol: t.symbol,
      dir: t.dir, volume: t.volume, entry: t.entry, exit: t.exit, R: t.R,
      net: M(t.net), risk: M(t.risk), manualOpen: t.manualOpen, manualClose: t.manualClose,
    })) : [],
    tradeCount: closedInRange.length,
    alerts: chrome.showAlerts && show ? alertsFor([a], trades, positions) : [],
  };

  });

  return jsonWithEtag(req, payload);
}
