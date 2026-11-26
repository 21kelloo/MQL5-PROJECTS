import { NextResponse } from 'next/server';
import { q, num } from '@/lib/db';
import { loadAccounts, loadTrades, equityCurve, alertsFor, strategyTable, dailyPnlRange, periodNet, propStatus, inRange } from '@/lib/metrics';
import { deepStats } from '@/lib/deepstats';
import { tagOf, strategyName } from '@/lib/strategies';
import { rangeFromSearch, loadSince } from '@/lib/range';
import { isAdminReq } from '@/lib/auth';
import { memo, DEFAULT_TTL_MS, timeBucket, jsonWithEtag } from '@/lib/cache';
import { viewCtx, visibleAccounts, flagsFor, labelFor, accountCard, maskStats, maskCurve, maskBars, publicChrome } from '@/lib/view';

export const runtime = 'nodejs';
export const dynamic = 'force-dynamic';

export async function GET(req: Request) {
  const sp = new URL(req.url).searchParams;
  const range = rangeFromSearch(sp);
  const isAdmin = await isAdminReq(req);
  const ctx = await viewCtx(isAdmin);
  const chrome = publicChrome(ctx);

  // Master switch: the admin can take the public site down without touching Vercel.
  if (!chrome.publicEnabled && !isAdmin) {
    return NextResponse.json({ generatedAt: new Date().toISOString(), isAdmin: false, offline: true, chrome }, { status: 200 });
  }

  // One computation per range per role per TTL, however many tabs are polling.
  const toKey = range.key === 'custom' ? range.toISO : 'now';
  const cacheKey = `ov|${range.key}|${range.fromISO}|${toKey}|${isAdmin}|${timeBucket()}`;
  const payload = await memo(cacheKey, DEFAULT_TTL_MS, async () => {

  // Each round trip to the database costs real latency, so the independent reads
  // go out together instead of one after another.
  const [all, loaded, allPositions, orderCounts, rawCurve] = await Promise.all([
    loadAccounts(),
    loadTrades(undefined, loadSince(range)),
    q('SELECT * FROM positions'),
    q('SELECT account_id, count(*) AS n FROM orders GROUP BY account_id'),
    equityCurve(undefined, range.fromISO, range.toISO, true),
  ]);
  const accounts = visibleAccounts(ctx, all);
  const ids = new Set(accounts.map(a => a.id));
  const { trades, cash } = loaded;
  const mine = trades.filter(t => ids.has(t.account_id));
  const positions = allPositions.filter(p => ids.has(Number(p.account_id)));

  const DAY = 86400000;
  const now = new Date();
  const dayStart = Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate());
  const monthStart = Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), 1);
  const closedInRange = inRange(mine, range.from, range.to);

  // ---- per account: everything in the account's OWN currency ------------------
  const cards = accounts.map((a, i) => {
    const flags = flagsFor(ctx, a.id);
    const mineTs = closedInRange.filter(t => t.account_id === a.id);
    const ps = positions.filter(p => Number(p.account_id) === a.id);
    const openRisk = ps.reduce((s, p) => s + num(p.risk), 0);
    const today = a.dayStartEquity > 0 ? a.equity - a.dayStartEquity : periodNet(mineTs, dayStart, false);
    const online = !!a.lastSeen && Date.now() - new Date(a.lastSeen).getTime() < 3 * 60000;
    const ds = deepStats(mineTs, false, a.equity);
    return {
      account: a, flags,
      card: accountCard({
        account: a, label: labelFor(ctx, a, i), flags, online,
        today, todayPct: a.dayStartEquity > 0 ? (today / a.dayStartEquity) * 100 : 0,
        month: periodNet(mineTs, monthStart, false),
        openRisk, openRiskPct: a.equity > 0 ? (openRisk / a.equity) * 100 : 0,
        positions: ps.length, orders: num(orderCounts.find(o => Number(o.account_id) === a.id)?.n),
        propStatus: propStatus(a), winRate: ds.winRate, pf: ds.pf, trades: ds.trades,
        equityUsd: a.equity * a.usdRate, balanceUsd: a.balance * a.usdRate,
      }),
      today, openRisk, mineTs,
    };
  });

  // ---- portfolio aggregate ----------------------------------------------------
  // For a visitor, aggregates are summed ONLY over accounts whose money is public.
  // Otherwise a single hidden-money account would have its equity revealed by the total.
  const moneyRows = cards.filter(c => c.flags.showMoney);
  const showTotals = chrome.showPortfolioMoney && moneyRows.length > 0;
  const moneyIds = new Set(moneyRows.map(c => c.account.id));
  const closedForTotals = closedInRange.filter(t => moneyIds.has(t.account_id));

  const byCurrency = [...new Set(moneyRows.map(c => c.account.currency || '?'))].sort().map(cur => {
    const rows = moneyRows.filter(c => (c.account.currency || '?') === cur);
    const rowIds = new Set(rows.map(c => c.account.id));
    return {
      currency: cur,
      accounts: rows.length,
      equity: rows.reduce((s, c) => s + c.account.equity, 0),
      balance: rows.reduce((s, c) => s + c.account.balance, 0),
      floating: rows.reduce((s, c) => s + c.account.floating, 0),
      today: rows.reduce((s, c) => s + c.today, 0),
      openRisk: rows.reduce((s, c) => s + c.openRisk, 0),
      rangeNet: closedInRange.filter(t => rowIds.has(t.account_id)).reduce((s, t) => s + t.net, 0),
    };
  });

  const totals = {
    accounts: accounts.length,
    online: cards.filter(c => c.card.online).length,
    positions: positions.length,
    orders: cards.reduce((s, c) => s + (c.card.orders ?? 0), 0),
    showMoney: showTotals,
    // USD-converted roll-up, clearly a conversion; byCurrency below is the exact truth
    equityUsd: showTotals ? moneyRows.reduce((s, c) => s + c.account.equity * c.account.usdRate, 0) : null,
    balanceUsd: showTotals ? moneyRows.reduce((s, c) => s + c.account.balance * c.account.usdRate, 0) : null,
    floatingUsd: showTotals ? moneyRows.reduce((s, c) => s + c.account.floating * c.account.usdRate, 0) : null,
    todayUsd: showTotals ? moneyRows.reduce((s, c) => s + c.today * c.account.usdRate, 0) : null,
    openRiskUsd: showTotals ? moneyRows.reduce((s, c) => s + c.openRisk * c.account.usdRate, 0) : null,
    rangeNetUsd: showTotals ? closedForTotals.reduce((s, t) => s + t.netUsd, 0) : null,
    depositsUsd: showTotals
      ? cash.filter(c => moneyIds.has(c.account_id)).reduce((s, c) => {
          const a = accounts.find(x => x.id === c.account_id);
          return s + c.amount * (a?.usdRate || 1);
        }, 0)
      : null,
    byCurrency: showTotals ? byCurrency : [],
  };

  // Reference capital for percentage figures. Computed over every visible account even
  // when money is hidden: only the resulting ratio is ever emitted, never this number,
  // and without it drawdown-% has no sane denominator.
  const refUsd = accounts.reduce((s, a) => s + a.equity * a.usdRate, 0);
  // When money is published, stats must be computed over exactly the accounts the
  // totals cover, or net would not reconcile with the header figure.
  // When money is hidden, nothing but ratios and counts leaves this function, so we
  // widen the base to every visible account - an aggregate win rate reveals no amount.
  const statsBase = showTotals ? closedForTotals : closedInRange;
  const portfolioStats = maskStats(deepStats(statsBase, true, refUsd), showTotals);

  // ---- tables -----------------------------------------------------------------
  const histIds = new Set(cards.filter(c => c.flags.showHistory).map(c => c.account.id));
  const posIds = new Set(cards.filter(c => c.flags.showPositions).map(c => c.account.id));
  const labelOf = new Map(cards.map(c => [c.account.id, c.card.label]));
  const moneyOf = new Map(cards.map(c => [c.account.id, c.flags.showMoney]));

  const recent = [...closedInRange].reverse().filter(t => histIds.has(t.account_id)).slice(0, 25).map(t => ({
    close: t.close, open: t.open, account: labelOf.get(t.account_id), strategy: t.strategy,
    symbol: t.symbol, dir: t.dir, volume: t.volume, entry: t.entry, exit: t.exit, R: t.R,
    net: moneyOf.get(t.account_id) ? t.net : null,
    currency: accounts.find(a => a.id === t.account_id)?.currency,
    manualOpen: t.manualOpen, manualClose: t.manualClose,
  }));

  const openPos = positions.filter(p => posIds.has(Number(p.account_id))).map(p => {
    const a = accounts.find(x => x.id === Number(p.account_id));
    const show = moneyOf.get(Number(p.account_id)) || false;
    return {
      account: labelOf.get(Number(p.account_id)), currency: a?.currency, symbol: p.symbol,
      type: num(p.type), volume: num(p.volume), strategy: strategyName(tagOf(p.comment, num(p.magic))),
      profit: show ? num(p.profit) + num(p.swap) : null,
      risk: show ? num(p.risk) : null,
      sl: num(p.sl), tp: num(p.tp), time_open: p.time_open,
    };
  });

  const strategies = chrome.showStrategies
    ? strategyTable(mine.filter(t => histIds.has(t.account_id)), accounts)
        .filter(s => !ctx.hiddenStrategies.has(s.tag))
        .map(s => ({
          tag: s.tag, name: s.name, trades: s.trades, winRate: s.winRate, pf: s.pf,
          netR: s.netR, avgR: s.avgR, last30R: s.last30R, lastTrade: s.lastTrade,
          netUsd: showTotals ? s.netUsd : null, last30: showTotals ? s.last30 : null,
          avgWin: showTotals ? s.avgWin : null, avgLoss: showTotals ? s.avgLoss : null,
          maxDD: showTotals ? s.maxDD : null, expectancy: showTotals ? s.expectancy : null,
          daily: showTotals ? s.daily : s.daily.map(() => 0),
          // per-account money would re-identify a hidden account, so visitors never get it
          accounts: isAdmin ? s.accounts : [],
          showMoney: showTotals,
        }))
    : [];

  // Alert text can quote money, so visitors only ever see alerts for money-public accounts.
  const alerts = chrome.showAlerts
    ? alertsFor(accounts.filter(a => isAdmin || moneyIds.has(a.id)), mine, positions).map(al => ({ ...al }))
    : [];

  return {
    generatedAt: new Date().toISOString(),
    isAdmin, chrome,
    range: { key: range.key, label: range.label, fromISO: range.fromISO, toISO: range.toISO },
    totals,
    stats: portfolioStats,
    curve: maskCurve(rawCurve, showTotals),
    daily: maskBars(dailyPnlRange(closedForTotals, range.from, Math.min(range.to, Date.now() + DAY), true), showTotals),
    accounts: cards.map(c => c.card),
    strategies, alerts, recent, positions: openPos,
  };

  });

  // Unchanged payload inside the TTL answers 304 with no body at all.
  return jsonWithEtag(req, payload);
}
