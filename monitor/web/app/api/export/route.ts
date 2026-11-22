import { loadAccounts, loadTrades, inRange } from '@/lib/metrics';
import { rangeFromSearch, loadSince } from '@/lib/range';
import { isAdminReq } from '@/lib/auth';
import { viewCtx, isVisible, flagsFor, labelFor } from '@/lib/view';

export const runtime = 'nodejs';
export const dynamic = 'force-dynamic';

// Excel treats a cell starting with = + - @ as a formula, so text from the terminal
// (symbols, comments, strategy names) is prefixed with an apostrophe before it lands
// in a cell. Plain numbers are exempt: quoting "-979.08" would turn every loss into
// text and break summing the column, which is the whole point of exporting it.
const NUMERIC = /^-?(\d+\.?\d*|\.\d+)$/;
const csvCell = (v: unknown): string => {
  if (v === null || v === undefined) return '';
  let s = String(v);
  if (!NUMERIC.test(s) && /^[=+\-@\t\r]/.test(s)) s = "'" + s;
  return /[",\r\n]/.test(s) ? '"' + s.replace(/"/g, '""') + '"' : s;
};
const csvRow = (cells: unknown[]) => cells.map(csvCell).join(',');

export async function GET(req: Request) {
  const sp = new URL(req.url).searchParams;
  const range = rangeFromSearch(sp);
  const isAdmin = await isAdminReq(req);
  const ctx = await viewCtx(isAdmin);

  if (!ctx.settings.public_enabled || ctx.settings.public_enabled === '0') {
    if (!isAdmin) return new Response('unavailable', { status: 404 });
  }

  const wanted = sp.get('account');
  const id = wanted && wanted !== 'all' ? parseInt(wanted, 10) : null;

  const all = await loadAccounts();
  let accounts = all.filter(a => isVisible(ctx, a.id));
  if (id !== null) {
    if (!Number.isFinite(id) || !accounts.some(a => a.id === id)) return new Response('not found', { status: 404 });
    accounts = accounts.filter(a => a.id === id);
  }
  // Only accounts whose history is public may be exported by a visitor.
  const exportable = accounts.filter(a => flagsFor(ctx, a.id).showHistory);
  if (!exportable.length) return new Response('nothing to export', { status: 403 });

  const ids = new Set(exportable.map(a => a.id));
  const { trades } = await loadTrades(id !== null ? id : undefined, loadSince(range));
  const rows = inRange(trades.filter(t => ids.has(t.account_id)), range.from, range.to);

  const labelOf = new Map(all.map((a, i) => [a.id, labelFor(ctx, a, i)]));
  const showMoneyOf = new Map(exportable.map(a => [a.id, flagsFor(ctx, a.id).showMoney]));
  const curOf = new Map(all.map(a => [a.id, a.currency]));

  const header = ['opened_utc', 'closed_utc', 'account', 'currency', 'strategy', 'symbol', 'direction',
                  'lots', 'entry', 'exit', 'risk', 'r_multiple', 'net', 'manual_open', 'manual_close'];
  const lines = [csvRow(header)];
  for (const t of rows) {
    const show = showMoneyOf.get(t.account_id) || false;
    lines.push(csvRow([
      t.open, t.close ?? '', labelOf.get(t.account_id) ?? '', curOf.get(t.account_id) ?? '',
      t.strategy, t.symbol, t.dir > 0 ? 'long' : 'short', t.volume,
      t.entry.toFixed(5), t.exit.toFixed(5),
      show ? t.risk.toFixed(2) : '', t.R === null ? '' : t.R.toFixed(3),
      show ? t.net.toFixed(2) : '', t.manualOpen ? 'yes' : 'no', t.manualClose ? 'yes' : 'no',
    ]));
  }

  const name = `sapsan-trades-${id !== null ? 'account' + id : 'portfolio'}-${range.key}-${new Date().toISOString().slice(0, 10)}.csv`;
  return new Response('﻿' + lines.join('\r\n') + '\r\n', {
    headers: {
      'Content-Type': 'text/csv; charset=utf-8',
      'Content-Disposition': `attachment; filename="${name}"`,
      'Cache-Control': 'no-store',
    },
  });
}
