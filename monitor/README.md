# Portfolio Monitor

A live website for all your MT5 accounts: total portfolio in USD, equity, every strategy, prop-firm limits and
warnings (manual trades, accounts out of sync, oversized losses, offline terminals). Dark glassmorphism design,
updates every 5 seconds.

![overview](docs/overview.jpg)

Two parts:

| Folder | What it is |
|---|---|
| `mt5/PortfolioReporter.mq5` | A small EA you attach once per MT5 terminal. It **never trades** and cannot receive commands: it only sends the account, open positions, pending orders and deals to the website. |
| `web/` | The website and its API (Next.js). Runs on your PC, on your VPS, or on Vercel. |

```
MT5 terminal --(HTTPS POST every 5 s)--> /api/ingest --> database --> website (login, live refresh)
```

## What the website shows
- **Overview:** total equity and balance in USD (cent accounts are divided by 100 automatically), today / week / month /
  all-time P&L, net deposits and return, win rate, profit factor, average win and loss, expectancy, max drawdown, net R,
  open risk, a 30-day equity curve, daily P&L bars, one card per account (live dot, today %, month, open risk, win rate,
  PF, prop-limit bars), the strategy table, open positions and the latest trades.
- **Account page:** the same for one account, plus margin, prop rules (daily loss used, room to the max-drawdown floor,
  target progress), every open position with its money at risk, pending orders and the full trade history.
- **Strategies page:** every strategy across all accounts: trades, win %, PF, average win and loss, net R, average R,
  max drawdown, 30-day curve and the result on each account.
- **Alerts:**
  - a terminal stopped reporting (VPS or internet down);
  - a manual trade, or an EA position closed by hand (from MT5's deal reason: desktop, mobile or web);
  - a trade lost more than 1.5x its planned risk (minimum lot, slippage);
  - an open position without a stop loss;
  - an account missed a signal that other accounts in the same group took (risk cap, minimum lot or rejected order);
  - a prop daily-loss or max-drawdown limit is 70 % / 90 % used, or the profit target is reached.

Strategy names come from the order comment the EAs write (`RB_v4` = RangeDE40, `LH_S1..S9` = Liquidity Hunter, ...;
see `web/lib/strategies.ts`). R uses the `r=` risk amount that SAPSAN writes in the comment.

## 1. Try it on your PC (no MT5 needed)
Needs Node.js 20 or newer (`node -v`).
```bash
cd monitor/web
npm install
cp .env.example .env.local      # Windows: copy .env.example .env.local
# edit .env.local: set INGEST_KEY, DASHBOARD_PASSWORD, SESSION_SECRET (any long random strings)
npm run build
npm start                       # http://localhost:3000
```
In a second terminal, feed it three fake accounts (60 days of history, then a live update every 5 s):
```bash
cd monitor/web
node scripts/simulate.mjs http://localhost:3000 <your INGEST_KEY>
```
Log in with `DASHBOARD_PASSWORD`. The data is stored in `web/data/` (embedded Postgres, no install needed).
Delete that folder to start empty before connecting real accounts.

## 2. Connect MT5
1. Copy `mt5/PortfolioReporter.mq5` to `MQL5/Experts/` in each terminal and compile it in MetaEditor.
2. In MT5: **Tools > Options > Expert Advisors > tick "Allow WebRequest for listed URL"** and add your site address,
   for example `https://monitor.yourdomain.com` or `http://127.0.0.1` (if the site runs on the same VPS).
3. Attach the EA to **one** chart (any symbol) per terminal. Inputs:
   - `ServerURL` - the site address, no trailing slash. `ApiKey` - the same value as `INGEST_KEY`.
   - `Label` - the name on the website (e.g. "Goat 5k"). `Group` - accounts running the same EA set (e.g. "SAPSAN")
     are compared for missed signals; use a different group (or empty) for test accounts.
   - Prop accounts: `PropStartBalance`, `PropDailyLossPct`, `PropMaxDDPct`, `PropTrailingDD`, `PropTargetPct`.
     Leave `PropStartBalance` at 0 for normal accounts.
   - `UsdRate` - leave 0 (USD = 1, USC = 0.01, other currencies use the live FX rate).
4. On the first run it uploads `BackfillDays` (90) of history and rebuilds the balance curve; after that it sends
   only new deals. The Experts tab shows `[Reporter] first upload done ...`.

For an account you do not control (someone else's prop account), log in with the **investor (read-only) password**:
the reporter still sees everything and nobody can trade from that terminal.

Use an address on port 80 (http) or 443 (https). If MT5 refuses an address with another port such as `:3000`
(WebRequest error in the Experts tab), run the site on port 80 or put it behind a reverse proxy on 443 (see below).

## 3. Host it

### Option A: your VPS (Windows), same machine as MT5
1. Install Node.js 20 LTS. Copy or clone the repo, then `cd monitor/web`, `npm install`, create `.env.local`, `npm run build`.
2. Keep it running on port 80 after logouts and reboots with pm2 (run these in `monitor/web`):
   ```bash
   npm install -g pm2 pm2-windows-startup
   pm2 start node_modules/next/dist/bin/next --name monitor -- start -p 80
   pm2 save
   pm2-startup install
   ```
3. MT5 on the same VPS then uses `ServerURL = http://127.0.0.1` (add `http://127.0.0.1` to the WebRequest list).
4. To open it from your phone, give it HTTPS. The simplest options:
   - **Cloudflare Tunnel** (free, no open ports): `cloudflared tunnel --url http://localhost:80`, or a named tunnel on your domain.
   - **Caddy** on 443 with your domain: `caddy reverse-proxy --from monitor.yourdomain.com --to localhost:80`.

The data stays in `monitor/web/data/` on the VPS (back up that folder).

### Option B: Vercel
Vercel cannot keep a local database folder, so use a free hosted Postgres:
1. Create a database at **Neon** (neon.tech) or with Vercel Postgres, and copy its connection string
   (`postgres://...?sslmode=require`).
2. Import the GitHub repo in Vercel, set **Root Directory = `monitor/web`**, Framework = Next.js.
3. Environment variables: `DATABASE_URL` (the Postgres URL), `INGEST_KEY`, `DASHBOARD_PASSWORD`, `SESSION_SECRET`.
4. Deploy, then use `https://<your-project>.vercel.app` as `ServerURL` in the EA and add it to MT5's WebRequest list.

Tables are created automatically on the first request, on both options.

## Security
- The EA only sends data out. The website has no way to place, change or close trades.
- `/api/ingest` needs the `INGEST_KEY`; every page and data API needs the dashboard login (signed cookie, 14 days).
- Use long random values for `INGEST_KEY`, `DASHBOARD_PASSWORD` and `SESSION_SECRET`, and HTTPS outside your VPS.
- Only add accounts whose owners agree.

## Limits (v1)
- The Experts log cannot be read by an EA (MT5 keeps it outside the EA's file sandbox), so a rejected order or a
  "skipped: open risk" line is not shown directly. It still shows up as a **missed signal** compared with the other
  accounts in the group. SAPSAN can be extended later to send those events.
- History times use today's server-to-UTC offset, so deals from before a daylight-saving change are shifted by an hour.
- Equity is stored once a minute per account; the curve before the reporter started is rebuilt from closed deals
  (balance only).
- "Missed signal" checks need at least two accounts in the same `Group` running the same strategies.

## Files
```
monitor/
  mt5/PortfolioReporter.mq5     the reporter EA
  web/app/api/ingest            receives the EA's data
  web/app/api/data/*            JSON for the pages (login required)
  web/app/page.tsx              overview      web/app/accounts/[id]  account page      web/app/strategies  strategies
  web/lib/metrics.ts            all statistics and alerts
  web/lib/strategies.ts         comment tag -> strategy name
  web/lib/db.ts, schema.ts      database (embedded PGlite folder, or Postgres via DATABASE_URL)
  web/scripts/simulate.mjs      fake accounts for testing
```
