import Link from 'next/link';
import { Brand } from '@/components/brand';
import { loadSettings } from '@/lib/settings';

export const dynamic = 'force-dynamic';

export default async function Login({ searchParams }: { searchParams: { e?: string; next?: string } }) {
  const settings = await loadSettings().catch(() => ({} as Record<string, string>));
  // only ever an in-app path, so ?next= cannot be used to bounce someone off-site
  const next = searchParams?.next && searchParams.next.startsWith('/') && !searchParams.next.startsWith('//')
    ? searchParams.next : '/admin';

  return (
    <div className="login">
      <form className="glass" method="post" action="/api/login">
        <Brand sub={false} headline={settings.public_headline} />
        <p className="sub" style={{ marginTop: 14 }}>
          Admin sign-in. The dashboard itself is open to everyone &mdash; the password is only for editing
          what the public can see.
        </p>
        <input type="hidden" name="next" value={next} />
        <input type="password" name="password" placeholder="Admin password" autoFocus autoComplete="current-password" />
        {searchParams?.e ? <p className="neg" style={{ marginTop: -6, fontSize: 13 }}>Wrong password.</p> : null}
        <button type="submit">Sign in</button>
        <p className="sub" style={{ marginTop: 4, fontSize: 13 }}>
          <Link href="/" style={{ color: 'inherit' }}>← Back to the dashboard</Link>
        </p>
      </form>
    </div>
  );
}
