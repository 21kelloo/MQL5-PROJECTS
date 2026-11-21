// SAPSAN brand mark and wordmark.
// Deliberately no 'use client': it is purely presentational, so the login
// page can keep rendering on the server.

// A stooping falcon - "sapsan" is the peregrine - drawn as two swept-back
// wings and a tapered tail. Kept to three flat shapes so it still reads at
// the 32px tile size; colour comes from currentColor.
export function FalconMark({ size = 18 }: { size?: number }) {
  return (
    <svg width={size} height={size} viewBox="0 0 24 24" aria-hidden="true" focusable="false">
      <path d="M12 13.6C10.4 8.8 7 5.8 2.4 6.4C6.6 7.8 9.6 10.4 11.2 14.6Z" fill="currentColor" />
      <path d="M12 13.6C13.6 8.8 17 5.8 21.6 6.4C17.4 7.8 14.4 10.4 12.8 14.6Z" fill="currentColor" />
      <path d="M12 11.4L13.2 19.4L12 21.8L10.8 19.4Z" fill="currentColor" />
    </svg>
  );
}

export function Brand({ sub = true }: { sub?: boolean }) {
  return (
    <div className="brand">
      <span className="logo"><FalconMark /></span>
      <span className="wm">SAPSAN</span>
      {sub ? <span className="wm-sub">Portfolio Monitor</span> : null}
    </div>
  );
}
