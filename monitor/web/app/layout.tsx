import './globals.css';
import type { ReactNode } from 'react';

export const metadata = { title: 'SAPSAN · Portfolio Monitor', description: 'Live view of all MT5 accounts' };

export default function RootLayout({ children }: { children: ReactNode }) {
  return (
    <html lang="en">
      <body>
        <div className="blob a" /><div className="blob b" /><div className="blob c" />
        {children}
      </body>
    </html>
  );
}
