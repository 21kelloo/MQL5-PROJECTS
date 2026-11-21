import { NextResponse, type NextRequest } from 'next/server';
import { COOKIE, checkSession } from './lib/auth';

// Everything needs a login except the login page/API and the EA's ingest endpoint (which uses its own key).
export async function middleware(req: NextRequest) {
  const p = req.nextUrl.pathname;
  if (p === '/login' || p.startsWith('/api/login') || p.startsWith('/api/ingest')) return NextResponse.next();
  const ok = await checkSession(req.cookies.get(COOKIE)?.value);
  if (ok) return NextResponse.next();
  if (p.startsWith('/api/')) return NextResponse.json({ error: 'unauthorized' }, { status: 401 });
  const url = req.nextUrl.clone(); url.pathname = '/login'; url.search = '';
  return NextResponse.redirect(url);
}

export const config = { matcher: ['/((?!_next/static|_next/image|favicon.ico).*)'] };
