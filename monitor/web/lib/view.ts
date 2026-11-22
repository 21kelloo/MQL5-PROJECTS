// What a visitor is allowed to see.
//
// Everything here is an ALLOWLIST: public payloads are built field by field from the
// admin's flags, rather than taking the full object and deleting the sensitive parts.
// That way a field added to the internal types later is private until someone
// deliberately publishes it, instead of leaking the moment it is introduced.
import type { Account } from './metrics';
import type { DeepStats, Bucket } from './deepstats';
import { loadOverrides, loadSettings, loadStrategyOverrides, defaultOverride, isOn, type AccountOverride } from './settings';
import { setStrategyNameOverrides } from './strategies';

export interface ViewCtx {
  isAdmin: boolean;
  overrides: Map<number, AccountOverride>;
  settings: Record<string, string>;
  hiddenStrategies: Set<string>;
}

// Loads the admin's configuration and installs the strategy-name overrides.
export async function viewCtx(isAdmin: boolean): Promise<ViewCtx> {
  const [overrides, settings, strategies] = await Promise.all([loadOverrides(), loadSettings(), loadStrategyOverrides()]);
  const names = new Map<string, string>();
  const hidden = new Set<string>();
  for (const s of strategies.values()) {
    if (s.name) names.set(s.tag, s.name);
    if (!s.visible) hidden.add(s.tag);
  }
  setStrategyNameOverrides(names);
  return { isAdmin, overrides, settings, hiddenStrategies: isAdmin ? new Set() : hidden };
}

// The admin sees everything; a visitor sees only what was switched on.
export function flagsFor(ctx: ViewCtx, id: number): AccountOverride {
  const o = ctx.overrides.get(id) || defaultOverride(id);
  if (!ctx.isAdmin) return o;
  return { ...o, visible: true, showMoney: true, showHistory: true, showPositions: true, showProp: true, showBroker: true };
}

export function isVisible(ctx: ViewCtx, id: number): boolean {
  const o = ctx.overrides.get(id) || defaultOverride(id);
  if (o.archived) return ctx.isAdmin;          // archived accounts stay in the admin list only
  return ctx.isAdmin || o.visible;
}

export function visibleAccounts(ctx: ViewCtx, accounts: Account[]): Account[] {
  const keep = accounts.filter(a => isVisible(ctx, a.id));
  const ord = (a: Account) => (ctx.overrides.get(a.id)?.sortOrder ?? 0);
  return keep.sort((a, b) => ord(a) - ord(b) || a.id - b.id);
}

// Public name. With no alias set we fall back to a positional name so the real MT5
// account name never reaches a visitor just because the admin forgot to type one.
export function labelFor(ctx: ViewCtx, a: Account, index: number): string {
  const o = ctx.overrides.get(a.id);
  if (ctx.isAdmin) return a.label;
  return (o?.alias && o.alias.trim()) || `Account ${index + 1}`;
}

const M = (show: boolean, v: number) => (show ? v : null);

// ---- account card on the overview ---------------------------------------------

export interface AccountCardInput {
  account: Account; label: string; flags: AccountOverride; online: boolean;
  today: number; todayPct: number; month: number; openRisk: number; openRiskPct: number;
  positions: number; orders: number; propStatus: any; winRate: number; pf: number | null;
  trades: number; equityUsd: number; balanceUsd: number;
}

export function accountCard(i: AccountCardInput) {
  const f = i.flags, show = f.showMoney;
  return {
    id: i.account.id,
    label: i.label,
    currency: i.account.currency,
    isReal: i.account.isReal,
    online: i.online,
    lastSeen: i.account.lastSeen,
    // identity: only with showBroker
    login: f.showBroker ? i.account.login : null,
    server: f.showBroker ? i.account.server : null,
    company: f.showBroker ? i.account.company : null,
    leverage: f.showBroker ? i.account.leverage : null,
    group: f.showBroker ? i.account.group : null,
    // money: only with showMoney
    equity: M(show, i.account.equity),
    balance: M(show, i.account.balance),
    floating: M(show, i.account.floating),
    equityUsd: M(show, i.equityUsd),
    balanceUsd: M(show, i.balanceUsd),
    today: M(show, i.today),
    month: M(show, i.month),
    openRisk: M(show, i.openRisk),
    // percentages and counts are always safe
    todayPct: i.todayPct,
    openRiskPct: i.openRiskPct,
    winRate: i.winRate,
    pf: i.pf,
    trades: i.trades,
    positions: f.showPositions ? i.positions : null,
    orders: f.showPositions ? i.orders : null,
    prop: f.showProp ? i.propStatus : null,
    showMoney: show,
  };
}

// ---- statistics ----------------------------------------------------------------

const maskBucket = (b: Bucket, show: boolean) => ({
  key: b.key, label: b.label, trades: b.trades, wins: b.wins,
  winRate: b.winRate, pf: b.pf, net: M(show, b.net),
});

// Money figures drop out when showMoney is off; ratios, percentages, counts and
// R-multiples stay, because they say how the account trades without saying how big it is.
export function maskStats(d: DeepStats, show: boolean) {
  return {
    trades: d.trades, wins: d.wins, losses: d.losses, breakeven: d.breakeven, winRate: d.winRate,
    pf: d.pf, payoff: d.payoff,
    grossProfit: M(show, d.grossProfit), grossLoss: M(show, d.grossLoss), net: M(show, d.net),
    avgTrade: M(show, d.avgTrade), avgWin: M(show, d.avgWin), avgLoss: M(show, d.avgLoss),
    best: M(show, d.best), worst: M(show, d.worst), expectancy: M(show, d.expectancy),
    maxDD: M(show, d.maxDD), stdDev: M(show, d.stdDev),
    equityPeak: M(show, d.equityPeak), equityTrough: M(show, d.equityTrough),
    maxDDPct: d.maxDDPct, recoveryFactor: d.recoveryFactor,
    sqn: d.sqn, kelly: d.kelly, sharpe: d.sharpe, sortino: d.sortino,
    rTrades: d.rTrades, netR: d.netR, avgR: d.avgR, bestR: d.bestR, worstR: d.worstR, stdDevR: d.stdDevR,
    maxWinStreak: d.maxWinStreak, maxLossStreak: d.maxLossStreak, currentStreak: d.currentStreak,
    avgDurationMin: d.avgDurationMin, avgWinDurationMin: d.avgWinDurationMin, avgLossDurationMin: d.avgLossDurationMin,
    firstTrade: d.firstTrade, lastTrade: d.lastTrade,
    tradingDays: d.tradingDays, tradesPerDay: d.tradesPerDay, tradesPerWeek: d.tradesPerWeek,
    largestWinPct: d.largestWinPct, largestLossPct: d.largestLossPct,
    byWeekday: d.byWeekday.map(b => maskBucket(b, show)),
    byHour: d.byHour.map(b => maskBucket(b, show)),
    bySymbol: d.bySymbol.map(b => maskBucket(b, show)),
    byStrategy: d.byStrategy.map(b => maskBucket(b, show)),
    byDirection: d.byDirection.map(b => maskBucket(b, show)),
    byMonth: d.byMonth.map(b => maskBucket(b, show)),
    rHistogram: d.rHistogram,
    showMoney: show,
  };
}

// ---- curves and bars -----------------------------------------------------------

/**
 * With money hidden, the curve is rebased to an index starting at 100 so the SHAPE
 * of the account is public while the size of it is not.
 */
export function maskCurve(curve: { t: string; balance: number; equity: number }[], show: boolean) {
  if (show) return curve.map(p => ({ t: p.t, balance: p.balance, equity: p.equity, indexed: false }));
  const base = curve.find(p => p.equity !== 0)?.equity ?? 0;
  if (!base) return curve.map(p => ({ t: p.t, balance: 0, equity: 0, indexed: true }));
  return curve.map(p => ({
    t: p.t,
    balance: (p.balance / base) * 100,
    equity: (p.equity / base) * 100,
    indexed: true,
  }));
}

export function maskBars(bars: { day: string; usd: number; step?: string }[], show: boolean) {
  return bars.map(b => ({ day: b.day, usd: show ? b.usd : 0, step: b.step, hidden: !show }));
}

// ---- site text -----------------------------------------------------------------

export function publicChrome(ctx: ViewCtx) {
  const s = ctx.settings;
  return {
    headline: s.public_headline,
    sub: s.public_sub,
    disclaimer: s.public_disclaimer,
    showAlerts: ctx.isAdmin || isOn(s.public_show_alerts),
    showStrategies: ctx.isAdmin || isOn(s.public_show_strategies),
    showPortfolioMoney: ctx.isAdmin || isOn(s.public_show_portfolio_money),
    publicEnabled: isOn(s.public_enabled),
  };
}
