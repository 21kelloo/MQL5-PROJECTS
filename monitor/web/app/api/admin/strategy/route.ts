import { NextResponse } from 'next/server';
import { isAdminReq } from '@/lib/auth';
import { invalidateAll } from '@/lib/cache';
import { saveStrategyOverride } from '@/lib/settings';

export const runtime = 'nodejs';
export const dynamic = 'force-dynamic';

export async function POST(req: Request) {
  if (!(await isAdminReq(req))) return NextResponse.json({ error: 'unauthorized' }, { status: 401 });
  const body = await req.json().catch(() => null);
  const tag = body && typeof body.tag === 'string' ? body.tag.trim() : '';
  if (!tag) return NextResponse.json({ error: 'tag required' }, { status: 400 });

  const patch: { name?: string | null; visible?: boolean } = {};
  if ('name' in body) {
    const raw = body.name === null || body.name === undefined ? null : String(body.name).trim().slice(0, 60);
    patch.name = raw ? raw : null;          // empty string clears the override
  }
  if ('visible' in body) patch.visible = !!body.visible;

  const saved = await saveStrategyOverride(tag, patch);
  invalidateAll();   // admin edits must show on the next poll, not after the TTL
  return NextResponse.json({ ok: true, strategy: saved });
}
