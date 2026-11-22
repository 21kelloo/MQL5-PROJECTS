import { NextResponse, type NextRequest } from 'next/server';
import { COOKIE, checkSession } from './lib/auth';

// Public site: the overview, account pages and strategies are open to anyone.
// What a visitor is actually allowed to SEE is decided server-side in lib/view.ts
// from the admin's per-account flags - never by hiding things in the browser.
//
// Only the admin panel and its write APIs need the password. The EA's /api/ingest
// keeps using its own bearer key and is deliberately left alone.
const ADMIN_ONLY = (p: string) => p === '/admin' || p.startsWith('/admin/') || p.startsWith('/api/admin');

export async function middleware(req: NextRequest) {
  const p = req.nextUrl.pathname;
  if (!ADMIN_ONLY(p)) return NextResponse.next();

  if (await checkSession(req.cookies.get(COOKIE)?.value)) return NextResponse.next();

  if (p.startsWith('/api/')) return NextResponse.json({ error: 'unauthorized' }, { status: 401 });
  const url = req.nextUrl.clone();
  url.pathname = '/login';
  url.search = `?next=${encodeURIComponent(p)}`;
  return NextResponse.redirect(url);
}

export const config = { matcher: ['/((?!_next/static|_next/image|favicon.ico).*)'] };
