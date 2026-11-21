// Fake MT5 accounts for testing the dashboard without MetaTrader.
// Usage:  node scripts/simulate.mjs [url] [ingestKey]      (defaults: http://localhost:3000, $INGEST_KEY)
//   --once   send one round (history + one snapshot) and exit
// It mimics exactly what the PortfolioReporter EA sends.
const url = (process.argv[2] && !process.argv[2].startsWith('--') ? process.argv[2] : 'http://localhost:3000').replace(/\/$/, '');
const key = (process.argv[3] && !process.argv[3].startsWith('--') ? process.argv[3] : process.env.INGEST_KEY) || 'change-me-long-random-string';
const once = process.argv.includes('--once');

const STRATS = [
  { tag: 'RB_v4', sym: 'GER40', mult: 1, wr: 0.45, rr: 1.8 }, { tag: 'RJ_v4', sym: 'USDJPY', mult: 1, wr: 0.42, rr: 2.0 },
  { tag: 'RG_v4', sym: 'XAUUSD', mult: 0.5, wr: 0.46, rr: 1.7 }, { tag: 'GS_v4', sym: 'XAUUSD', mult: 1, wr: 0.55, rr: 1.0 },
  { tag: 'AC_v4', sym: 'XAUUSD', mult: 0.5, wr: 0.2, rr: 4.5 }, { tag: 'VB_v4', sym: 'NAS100', mult: 1, wr: 0.55, rr: 0.9 },
  { tag: 'NO_v4', sym: 'NAS100', mult: 1, wr: 0.38, rr: 2.6 }, { tag: 'NM_v4', sym: 'NAS100', mult: 0.5, wr: 0.4, rr: 2.2 },
  { tag: 'DC_v4', sym: 'XAUUSD', mult: 1, wr: 0.5, rr: 1.6 }, { tag: 'LH_S4', sym: 'XAUUSD', mult: 0.2, wr: 0.85, rr: 0.25 },
];
const PX = { GER40: 25000, USDJPY: 159.4, XAUUSD: 3700, NAS100: 27000 };
const ACCS = [
  { login: 27029126, server: 'VantageMarkets-Live 21', name: 'Live CENT STP', label: 'Vantage cent (mine)', company: 'Vantage Markets', currency: 'USC', usd_rate: 0.01, balance: 90000, risk: 0.01, group: 'SAPSAN', is_real: true },
  { login: 316119376, server: 'BrightFunded-Server', name: 'BrightFunded 10k', label: 'BrightFunded 10k', company: 'BrightFunded Ltd.', currency: 'USD', usd_rate: 1, balance: 10000, risk: 0.005, group: 'SAPSAN', is_real: true,
    prop: { start_balance: 10000, daily_loss_pct: 5, max_dd_pct: 10, dd_trailing: false, target_pct: 8 } },
  { login: 315482862, server: 'GoatFunded-Server', name: 'Goat 5k', label: 'Goat funded 5k', company: 'Goat Funded Ltd.', currency: 'USD', usd_rate: 1, balance: 5000, risk: 0.008, group: 'SAPSAN', is_real: true,
    prop: { start_balance: 5000, daily_loss_pct: 4, max_dd_pct: 8, dd_trailing: true, target_pct: 0 } },
];
let seed = 7; const rnd = () => ((seed = (seed * 16807) % 2147483647) / 2147483647);
const now = () => Math.floor(Date.now() / 1000);

function history(acc, idx) {
  const deals = [], hist = []; let tk = 1000000 * (idx + 1), bal = acc.balance, t = now() - 60 * 86400;
  deals.push({ ticket: tk++, order: 0, position_id: 0, time: t - 3600, symbol: '', type: 2, entry: 0, volume: 0, price: 0, profit: bal, commission: 0, swap: 0, fee: 0, magic: 0, comment: 'Deposit', reason: 0 });
  hist.push({ t: t - 3600, balance: bal, equity: bal });
  seed = 7;                                                    // same signals on every account
  for (let day = 0; day < 60; day++) {
    const d0 = t + day * 86400; const wd = new Date(d0 * 1000).getUTCDay(); if (wd === 0 || wd === 6) continue;
    for (const s of STRATS) {
      if (rnd() > 0.45) continue;
      const open = d0 + Math.floor(rnd() * 20 * 3600), close = open + 600 + Math.floor(rnd() * 5 * 3600);
      const riskMoney = bal * acc.risk * s.mult, win = rnd() < s.wr, buy = rnd() < 0.55;
      let net = win ? riskMoney * s.rr * (0.6 + rnd() * 0.5) : -riskMoney * (0.9 + rnd() * 0.25);
      const manualClose = idx === 1 && win && (tk % 13 === 0); if (manualClose) net *= 0.3;
      const pos = tk; const px = PX[s.sym] * (1 + (rnd() - 0.5) * 0.02), vol = +(0.05 + rnd() * 0.4).toFixed(2);
      deals.push({ ticket: tk++, order: pos, position_id: pos, time: open, symbol: s.sym, type: buy ? 0 : 1, entry: 0, volume: vol, price: +px.toFixed(3), profit: 0, commission: -0.2 * vol, swap: 0, fee: 0, magic: 770000 + idx, comment: `${s.tag} r=${riskMoney.toFixed(2)}`, reason: 3 });
      deals.push({ ticket: tk++, order: pos + 1, position_id: pos, time: close, symbol: s.sym, type: buy ? 1 : 0, entry: 1, volume: vol, price: +(px * (1 + (buy ? 1 : -1) * net / 1e6)).toFixed(3), profit: +net.toFixed(2), commission: -0.2 * vol, swap: 0, fee: 0, magic: 770000 + idx, comment: win ? '[tp]' : '[sl]', reason: manualClose ? 1 : win ? 5 : 4 });
      bal += net - 0.4 * vol; hist.push({ t: close, balance: +bal.toFixed(2), equity: +bal.toFixed(2) });
    }
  }
  if (idx === 1) {                                             // one manual trade on the prop account, like the real one
    const tt = now() - 2 * 86400, p = tk;
    deals.push({ ticket: tk++, order: p, position_id: p, time: tt, symbol: 'XAUUSD', type: 1, entry: 0, volume: 0.2, price: 3537.75, profit: 0, commission: -0.35, swap: 0, fee: 0, magic: 0, comment: '', reason: 0 });
    deals.push({ ticket: tk++, order: p + 1, position_id: p, time: tt + 44, symbol: 'XAUUSD', type: 0, entry: 1, volume: 0.2, price: 3541.87, profit: -82.4, commission: -0.35, swap: 0, fee: 0, magic: 0, comment: '[sl 3541.82]', reason: 4 });
    bal -= 83.1;
  }
  return { deals, hist, bal };
}

async function post(body) {
  const r = await fetch(`${url}/api/ingest`, { method: 'POST', headers: { 'content-type': 'application/json', authorization: `Bearer ${key}` }, body: JSON.stringify(body) });
  const j = await r.json().catch(() => ({}));
  if (!r.ok) throw new Error(`${r.status} ${JSON.stringify(j)}`);
  return j;
}

const state = ACCS.map((a, i) => ({ a, ...history(a, i), drift: 0 }));
for (const s of state) {
  for (let i = 0; i < s.deals.length; i += 800) {
    const j = await post({ account: snap(s), deals: s.deals.slice(i, i + 800), equity_history: i === 0 ? s.hist : undefined });
    console.log(s.a.label, 'history', j);
  }
}
function snap(s) {
  const eq = s.bal + s.drift;
  return { login: s.a.login, server: s.a.server, name: s.a.name, label: s.a.label, group: s.a.group, company: s.a.company,
    currency: s.a.currency, usd_rate: s.a.usd_rate, leverage: 500, is_real: s.a.is_real, balance: +s.bal.toFixed(2), equity: +eq.toFixed(2),
    margin: 120, free_margin: +(eq - 120).toFixed(2), floating: +s.drift.toFixed(2), day_start_balance: +(s.bal - 25).toFixed(2),
    day_start_equity: +(s.bal - 25).toFixed(2), server_time: new Date().toISOString().slice(0, 19), ea_version: 'simulator', prop: s.a.prop || {} };
}
async function round() {
  for (const s of state) {
    s.drift += (Math.random() - 0.5) * s.bal * 0.002;
    const p = s.bal * s.a.risk;
    const positions = [
      { ticket: 9000001, symbol: 'XAUUSD', type: 0, volume: 0.12, price_open: 3700.5, sl: 3680, tp: 3760, price_current: 3700.5 + s.drift / 12, profit: +s.drift.toFixed(2), swap: 0, risk: +p.toFixed(2), magic: 770032, comment: `RG_v4 r=${(p / 2).toFixed(2)}`, time_open: now() - 3000 },
      { ticket: 9000002, symbol: 'GER40', type: 1, volume: 0.1, price_open: 25060, sl: 25240, tp: 0, price_current: 25010, profit: 50, swap: 0, risk: +p.toFixed(2), magic: 770051, comment: `RB_v4 r=${p.toFixed(2)}`, time_open: now() - 7200 },
    ];
    const orders = [{ ticket: 9100001, symbol: 'USDJPY', type: 4, volume: 2, price: 159.84, sl: 159.11, tp: 0, magic: 770031, comment: `RJ_v4 r=${p.toFixed(2)}`, time_setup: now() - 9000 }];
    await post({ account: snap(s), positions, orders, deals: [] });
  }
}
await round(); console.log('snapshot sent at', new Date().toISOString());
if (!once) { console.log('sending a snapshot every 5 s, Ctrl+C to stop'); setInterval(() => round().catch(e => console.error(e.message)), 5000); }
