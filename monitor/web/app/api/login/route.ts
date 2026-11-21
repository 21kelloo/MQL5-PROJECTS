import { NextResponse } from 'next/server';
import { COOKIE, checkPassword, makeSession } from '@/lib/auth';

export const runtime = 'nodejs';

export async function POST(req: Request) {
  const form = await req.formData().catch(() => null);
  const pw = String(form?.get('password') || '');
  if (!checkPassword(pw) || !process.env.SESSION_SECRET) {
    await new Promise(r => setTimeout(r, 800));                    // slow down guessing
    return NextResponse.redirect(new URL('/login?e=1', req.url), 303);
  }
  const res = NextResponse.redirect(new URL('/', req.url), 303);
  res.cookies.set(COOKIE, await makeSession(), {
    httpOnly: true, sameSite: 'lax', path: '/', maxAge: 14 * 86400,
    secure: new URL(req.url).protocol === 'https:',
  });
  return res;
}
