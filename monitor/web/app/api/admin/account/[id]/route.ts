import { NextResponse } from 'next/server';
import { isAdminReq } from '@/lib/auth';
import { invalidateAll } from '@/lib/cache';
import { saveOverride, archiveAccount, purgeAccount, type AccountOverride } from '@/lib/settings';

export const runtime = 'nodejs';
export const dynamic = 'force-dynamic';

const BOOL_KEYS: (keyof AccountOverride)[] = ['visible', 'showMoney', 'showHistory', 'showPositions', 'showProp', 'showBroker', 'archived'];

export async function POST(req: Request, { params }: { params: { id: string } }) {
  if (!(await isAdminReq(req))) return NextResponse.json({ error: 'unauthorized' }, { status: 401 });
  const id = parseInt(params.id, 10);
  if (!Number.isFinite(id)) return NextResponse.json({ error: 'bad id' }, { status: 400 });

  const body = await req.json().catch(() => null);
  if (!body || typeof body !== 'object') return NextResponse.json({ error: 'bad body' }, { status: 400 });

  // Allowlist the patch: never let an arbitrary key reach the UPDATE.
  const patch: Partial<AccountOverride> = {};
  for (const k of BOOL_KEYS) if (k in body) (patch as any)[k] = !!body[k];
  if ('alias' in body) {
    const raw = body.alias === null || body.alias === undefined ? null : String(body.alias).trim().slice(0, 60);
    patch.alias = raw ? raw : null;
  }
  if ('sortOrder' in body) {
    const n = Number(body.sortOrder);
    patch.sortOrder = Number.isFinite(n) ? Math.trunc(n) : 0;
  }

  const saved = await saveOverride(id, patch);
  invalidateAll();   // admin edits must show on the next poll, not after the TTL
  return NextResponse.json({ ok: true, override: saved });
}

// ?purge=1 wipes the history too. Without it the account is only archived (hidden),
// and the EA keeps updating the rows as before.
export async function DELETE(req: Request, { params }: { params: { id: string } }) {
  if (!(await isAdminReq(req))) return NextResponse.json({ error: 'unauthorized' }, { status: 401 });
  const id = parseInt(params.id, 10);
  if (!Number.isFinite(id)) return NextResponse.json({ error: 'bad id' }, { status: 400 });

  const purge = new URL(req.url).searchParams.get('purge') === '1';
  if (purge) { await purgeAccount(id); invalidateAll(); return NextResponse.json({ ok: true, purged: true }); }
  const o = await archiveAccount(id);
  invalidateAll();   // admin edits must show on the next poll, not after the TTL
  return NextResponse.json({ ok: true, archived: true, override: o });
}
