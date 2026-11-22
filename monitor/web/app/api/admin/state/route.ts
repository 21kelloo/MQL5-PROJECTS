import { NextResponse } from 'next/server';
import { q, num } from '@/lib/db';
import { loadAccounts, loadTrades } from '@/lib/metrics';
import { isAdminReq } from '@/lib/auth';
import { loadOverrides, loadSettings, loadStrategyOverrides, defaultOverride, SETTING_DEFAULTS } from '@/lib/settings';
import { builtInStrategyName } from '@/lib/strategies';

export const runtime = 'nodejs';
export const dynamic = 'force-dynamic';

// The admin's own view: real MT5 names, every flag, and the strategy tags actually
// seen in the data so they can be renamed or hidden.
export async function GET(req: Request) {
  if (!(await isAdminReq(req))) return NextResponse.json({ error: 'unauthorized' }, { status: 401 });

  const [accounts, overrides, settings, strategyOverrides] = await Promise.all([
    loadAccounts(), loadOverrides(), loadSettings(), loadStrategyOverrides(),
  ]);
  const { trades } = await loadTrades();
  const counts = new Map<number, number>();
  for (const t of trades) if (t.closed) counts.set(t.account_id, (counts.get(t.account_id) || 0) + 1);

  const tagRows = await q('SELECT DISTINCT comment, magic FROM deals WHERE type IN (0,1)');
  const seen = new Set<string>();
  for (const t of trades) if (t.tag) seen.add(t.tag);

  return NextResponse.json({
    generatedAt: new Date().toISOString(),
    settings, settingDefaults: SETTING_DEFAULTS,
    accounts: accounts.map(a => ({
      id: a.id,
      realLabel: a.label,          // the real MT5 name, admin only
      realName: a.name,
      login: a.login,
      server: a.server,
      company: a.company,
      currency: a.currency,
      isReal: a.isReal,
      equity: a.equity,
      balance: a.balance,
      usdRate: a.usdRate,
      lastSeen: a.lastSeen,
      online: !!a.lastSeen && Date.now() - new Date(a.lastSeen).getTime() < 3 * 60000,
      closedTrades: counts.get(a.id) || 0,
      hasProp: a.prop.start > 0,
      override: overrides.get(a.id) || defaultOverride(a.id),
    })),
    strategies: [...seen].sort().map(tag => {
      const o = strategyOverrides.get(tag);
      return { tag, builtIn: builtInStrategyName(tag), name: o?.name ?? null, visible: o ? o.visible : true };
    }),
    tagSamples: tagRows.slice(0, 40).map(r => ({ comment: r.comment, magic: num(r.magic) })),
  });
}
