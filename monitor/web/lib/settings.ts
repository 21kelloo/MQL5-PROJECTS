// Admin-editable settings: site text, per-account public visibility, strategy name overrides.
// Nothing here touches the ingest path or the EA contract - these tables are written only by /api/admin/*.
import { q } from './db';

export interface AccountOverride {
  accountId: number;
  alias: string | null;        // name the public sees instead of the real MT5 label
  visible: boolean;            // account appears publicly at all
  showMoney: boolean;          // money figures (balance, equity, P&L) vs percentages only
  showHistory: boolean;        // trade history table
  showPositions: boolean;      // open positions / pending orders
  showProp: boolean;           // prop-firm limit bars
  showBroker: boolean;         // broker, server and login number
  archived: boolean;           // hidden everywhere, including admin lists
  sortOrder: number;
}

// "Nothing until I enable it": every flag starts false, so a brand new account is
// invisible to the public until the admin switches it on.
export function defaultOverride(accountId: number): AccountOverride {
  return { accountId, alias: null, visible: false, showMoney: false, showHistory: false,
           showPositions: false, showProp: false, showBroker: false, archived: false, sortOrder: 0 };
}

function rowToOverride(r: any): AccountOverride {
  return {
    accountId: Number(r.account_id), alias: r.alias ?? null, visible: !!r.visible,
    showMoney: !!r.show_money, showHistory: !!r.show_history, showPositions: !!r.show_positions,
    showProp: !!r.show_prop, showBroker: !!r.show_broker, archived: !!r.archived,
    sortOrder: Number(r.sort_order || 0),
  };
}

export async function loadOverrides(): Promise<Map<number, AccountOverride>> {
  const rows = await q('SELECT * FROM account_public');
  return new Map(rows.map(r => [Number(r.account_id), rowToOverride(r)]));
}

export async function overrideFor(id: number): Promise<AccountOverride> {
  const rows = await q('SELECT * FROM account_public WHERE account_id=$1', [id]);
  return rows.length ? rowToOverride(rows[0]) : defaultOverride(id);
}

export async function saveOverride(id: number, patch: Partial<AccountOverride>): Promise<AccountOverride> {
  const cur = await overrideFor(id);
  const next: AccountOverride = { ...cur, ...patch, accountId: id };
  await q(`INSERT INTO account_public
             (account_id, alias, visible, show_money, show_history, show_positions, show_prop, show_broker, archived, sort_order, updated_at)
           VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10, now())
           ON CONFLICT (account_id) DO UPDATE SET
             alias=$2, visible=$3, show_money=$4, show_history=$5, show_positions=$6,
             show_prop=$7, show_broker=$8, archived=$9, sort_order=$10, updated_at=now()`,
    [id, next.alias, next.visible, next.showMoney, next.showHistory, next.showPositions,
     next.showProp, next.showBroker, next.archived, next.sortOrder]);
  return next;
}

export interface StrategyOverride { tag: string; name: string | null; visible: boolean; }

export async function loadStrategyOverrides(): Promise<Map<string, StrategyOverride>> {
  const rows = await q('SELECT * FROM strategy_public');
  return new Map(rows.map(r => [String(r.tag), { tag: String(r.tag), name: r.name ?? null, visible: r.visible === null || r.visible === undefined ? true : !!r.visible }]));
}

export async function saveStrategyOverride(tag: string, patch: Partial<StrategyOverride>) {
  const all = await loadStrategyOverrides();
  const cur = all.get(tag) || { tag, name: null, visible: true };
  const next = { ...cur, ...patch, tag };
  await q(`INSERT INTO strategy_public (tag, name, visible, updated_at) VALUES ($1,$2,$3, now())
           ON CONFLICT (tag) DO UPDATE SET name=$2, visible=$3, updated_at=now()`,
    [tag, next.name, next.visible]);
  return next;
}

// ---- site-wide text / switches -------------------------------------------------

export const SETTING_DEFAULTS: Record<string, string> = {
  public_enabled:    '1',
  public_headline:   'SAPSAN',
  public_sub:        'Live trading performance',
  public_disclaimer: 'Past performance does not guarantee future results. Figures are published for information only and are not an offer or investment advice.',
  public_show_alerts: '0',
  public_show_strategies: '0',
  public_show_portfolio_money: '0',
};

export async function loadSettings(): Promise<Record<string, string>> {
  const rows = await q('SELECT k, v FROM settings');
  const out = { ...SETTING_DEFAULTS };
  for (const r of rows) if (r.v !== null && r.v !== undefined) out[String(r.k)] = String(r.v);
  return out;
}

export async function saveSettings(patch: Record<string, string>) {
  for (const [k, v] of Object.entries(patch)) {
    await q(`INSERT INTO settings (k, v) VALUES ($1,$2) ON CONFLICT (k) DO UPDATE SET v=$2`, [k, String(v)]);
  }
  return loadSettings();
}

export const isOn = (v: string | undefined) => v === '1' || v === 'true';

// ---- destructive admin actions -------------------------------------------------

// Archive keeps the rows (the EA will keep updating them) but hides the account everywhere.
export async function archiveAccount(id: number) {
  return saveOverride(id, { archived: true, visible: false });
}

// Purge deletes the account and all of its history. The EA will recreate the accounts
// row on its next push, with a fresh id, and backfill InpBackfillDays of deals again.
export async function purgeAccount(id: number) {
  await q('DELETE FROM deals WHERE account_id=$1', [id]);
  await q('DELETE FROM positions WHERE account_id=$1', [id]);
  await q('DELETE FROM orders WHERE account_id=$1', [id]);
  await q('DELETE FROM equity_points WHERE account_id=$1', [id]);
  await q('DELETE FROM account_public WHERE account_id=$1', [id]);
  await q('DELETE FROM accounts WHERE id=$1', [id]);
}
