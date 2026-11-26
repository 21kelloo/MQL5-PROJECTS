import { NextResponse } from 'next/server';
import { isAdminReq } from '@/lib/auth';
import { invalidateAll } from '@/lib/cache';
import { saveSettings, SETTING_DEFAULTS } from '@/lib/settings';

export const runtime = 'nodejs';
export const dynamic = 'force-dynamic';

const MAX_LEN: Record<string, number> = {
  public_headline: 60, public_sub: 120, public_disclaimer: 600,
};

export async function POST(req: Request) {
  if (!(await isAdminReq(req))) return NextResponse.json({ error: 'unauthorized' }, { status: 401 });
  const body = await req.json().catch(() => null);
  if (!body || typeof body !== 'object') return NextResponse.json({ error: 'bad body' }, { status: 400 });

  // Only known keys, and text is length-capped so the public page cannot be flooded.
  const patch: Record<string, string> = {};
  for (const k of Object.keys(SETTING_DEFAULTS)) {
    if (!(k in body)) continue;
    const v = body[k];
    patch[k] = typeof v === 'boolean' ? (v ? '1' : '0') : String(v ?? '').slice(0, MAX_LEN[k] ?? 200);
  }
  if (!Object.keys(patch).length) return NextResponse.json({ error: 'nothing to save' }, { status: 400 });

  const settings = await saveSettings(patch);
  invalidateAll();   // admin edits must show on the next poll, not after the TTL
  return NextResponse.json({ ok: true, settings });
}
