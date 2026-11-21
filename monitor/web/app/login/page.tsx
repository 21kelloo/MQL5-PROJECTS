import { Brand } from '@/components/brand';
export default function Login({ searchParams }: { searchParams: { e?: string } }) {
  return (
    <div className="login">
      <form className="glass" method="post" action="/api/login">
        <Brand sub={false} />
        <p className="sub" style={{ marginTop: 14 }}>Live view of every MT5 account.</p>
        <input type="password" name="password" placeholder="Password" autoFocus autoComplete="current-password" />
        {searchParams?.e ? <p className="neg" style={{ marginTop: -6, fontSize: 13 }}>Wrong password.</p> : null}
        <button type="submit">Sign in</button>
      </form>
    </div>
  );
}
