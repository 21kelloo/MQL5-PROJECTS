// Login cookie: "<expiry ms>.<hex HMAC-SHA256(expiry)>" signed with SESSION_SECRET.
// Uses Web Crypto so it also runs in the (edge) middleware.
export const COOKIE = 'pm_session';
const enc = new TextEncoder();

async function hmac(msg: string): Promise<string> {
  const secret = process.env.SESSION_SECRET || '';
  const key = await crypto.subtle.importKey('raw', enc.encode(secret), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  const sig = await crypto.subtle.sign('HMAC', key, enc.encode(msg));
  return Array.from(new Uint8Array(sig)).map(b => b.toString(16).padStart(2, '0')).join('');
}

function safeEqual(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let d = 0;
  for (let i = 0; i < a.length; i++) d |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return d === 0;
}

export async function makeSession(days = 14): Promise<string> {
  const exp = String(Date.now() + days * 86400000);
  return `${exp}.${await hmac(exp)}`;
}

export async function checkSession(v: string | undefined): Promise<boolean> {
  if (!v || !process.env.SESSION_SECRET) return false;
  const i = v.indexOf('.');
  if (i < 0) return false;
  const exp = v.slice(0, i), sig = v.slice(i + 1);
  if (!(Number(exp) > Date.now())) return false;
  return safeEqual(sig, await hmac(exp));
}

// Reads the admin session straight off a Request, for route handlers. The public
// routes are not gated by the middleware any more, so each one asks for itself
// whether the caller is the admin and builds its payload accordingly.
export async function isAdminReq(req: Request): Promise<boolean> {
  const cookie = req.headers.get('cookie') || '';
  const m = cookie.match(new RegExp('(?:^|;\\s*)' + COOKIE + '=([^;]+)'));
  if (!m) return false;
  try { return await checkSession(decodeURIComponent(m[1])); } catch { return false; }
}

export function checkPassword(p: string): boolean {
  const want = process.env.DASHBOARD_PASSWORD || '';
  return want.length > 0 && safeEqual(p, want);
}

export function checkIngestKey(h: string | null): boolean {
  const want = process.env.INGEST_KEY || '';
  const got = (h || '').replace(/^Bearer\s+/i, '');
  return want.length > 0 && safeEqual(got, want);
}
