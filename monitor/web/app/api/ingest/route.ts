// The reporter EA posts here every few seconds. Auth: header "Authorization: Bearer <INGEST_KEY>".
// Body (all times are UTC unix seconds; the EA converts from server time):
// { account:{login,server,name,company,currency,usd_rate,leverage,is_real,balance,equity,margin,free_margin,floating,
//            day_start_balance,day_start_equity,server_time,ea_version,label,group,
//            prop:{start_balance,daily_loss_pct,max_dd_pct,dd_trailing,target_pct}},
//   positions:[{ticket,symbol,type,volume,price_open,sl,tp,price_current,profit,swap,risk,magic,comment,time_open}],
//   orders:[{ticket,symbol,type,volume,price,sl,tp,magic,comment,time_setup}],
//   deals:[{ticket,order,position_id,time,symbol,type,entry,volume,price,profit,commission,swap,fee,magic,comment,reason}] }
import { NextResponse } from 'next/server';
import { q, num } from '@/lib/db';
import { checkIngestKey } from '@/lib/auth';

export const runtime = 'nodejs';
export const dynamic = 'force-dynamic';

const ts = (s: any) => (s ? new Date(num(s) * 1000).toISOString() : null);
const str = (s: any, n = 200) => (s == null ? null : String(s).slice(0, n));

export async function POST(req: Request) {
  if (!checkIngestKey(req.headers.get('authorization'))) return NextResponse.json({ error: 'bad key' }, { status: 401 });
  let body: any;
  try { body = await req.json(); } catch { return NextResponse.json({ error: 'bad json' }, { status: 400 }); }
  const a = body?.account;
  if (!a || !a.login || !a.server) return NextResponse.json({ error: 'account.login and account.server required' }, { status: 400 });
  const p = a.prop || {};

  const rows = await q<{ id: number; peak_equity: number }>(
    `INSERT INTO accounts (login, server, name, label, grp, company, currency, usd_rate, leverage, is_real, balance, equity, margin,
        free_margin, floating, day_start_balance, day_start_equity, server_time, ea_version,
        prop_start_balance, prop_daily_loss_pct, prop_max_dd_pct, prop_dd_trailing, prop_target_pct, peak_equity, last_seen)
     VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17,$18,$19,$20,$21,$22,$23,$24,$12, now())
     ON CONFLICT (login, server) DO UPDATE SET name=$3, label=$4, grp=$5, company=$6, currency=$7, usd_rate=$8, leverage=$9,
        is_real=$10, balance=$11, equity=$12, margin=$13, free_margin=$14, floating=$15, day_start_balance=$16,
        day_start_equity=$17, server_time=$18, ea_version=$19, prop_start_balance=$20, prop_daily_loss_pct=$21,
        prop_max_dd_pct=$22, prop_dd_trailing=$23, prop_target_pct=$24,
        peak_equity=GREATEST(COALESCE(accounts.peak_equity,0), $12), last_seen=now()
     RETURNING id, peak_equity`,
    [num(a.login), str(a.server), str(a.name), str(a.label), str(a.group), str(a.company), str(a.currency, 10),
     num(a.usd_rate) || 1, Math.round(num(a.leverage)), !!a.is_real, num(a.balance), num(a.equity), num(a.margin),
     num(a.free_margin), num(a.floating), num(a.day_start_balance), num(a.day_start_equity), str(a.server_time, 30),
     str(a.ea_version, 60), num(p.start_balance), num(p.daily_loss_pct), num(p.max_dd_pct), !!p.dd_trailing, num(p.target_pct)]);
  const id = rows[0].id;

  if (Array.isArray(body.positions)) {
    await q('DELETE FROM positions WHERE account_id=$1', [id]);
    for (const x of body.positions.slice(0, 500))
      await q(`INSERT INTO positions VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15) ON CONFLICT DO NOTHING`,
        [id, num(x.ticket), str(x.symbol, 40), Math.round(num(x.type)), num(x.volume), num(x.price_open), num(x.sl), num(x.tp),
         num(x.price_current), num(x.profit), num(x.swap), num(x.risk), num(x.magic), str(x.comment, 60), ts(x.time_open)]);
  }
  if (Array.isArray(body.orders)) {
    await q('DELETE FROM orders WHERE account_id=$1', [id]);
    for (const x of body.orders.slice(0, 500))
      await q(`INSERT INTO orders VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11) ON CONFLICT DO NOTHING`,
        [id, num(x.ticket), str(x.symbol, 40), Math.round(num(x.type)), num(x.volume), num(x.price), num(x.sl), num(x.tp),
         num(x.magic), str(x.comment, 60), ts(x.time_setup)]);
  }
  let maxDeal = 0, added = 0;
  if (Array.isArray(body.deals)) {
    for (const x of body.deals.slice(0, 1000)) {
      const r = await q(`INSERT INTO deals VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17)
                         ON CONFLICT (account_id, ticket) DO NOTHING RETURNING ticket`,
        [id, num(x.ticket), num(x.order), num(x.position_id), ts(x.time), str(x.symbol, 40), Math.round(num(x.type)),
         Math.round(num(x.entry)), num(x.volume), num(x.price), num(x.profit), num(x.commission), num(x.swap), num(x.fee),
         num(x.magic), str(x.comment, 60), Math.round(num(x.reason))]);
      added += r.length; maxDeal = Math.max(maxDeal, num(x.ticket));
    }
  }
  // optional backfill of the curve (the EA rebuilds past balance from the deal history on its first run)
  if (Array.isArray(body.equity_history)) {
    for (const x of body.equity_history.slice(0, 5000))
      if (x && x.t) await q('INSERT INTO equity_points VALUES ($1,$2,$3,$4) ON CONFLICT DO NOTHING', [id, ts(x.t), num(x.balance), num(x.equity ?? x.balance)]);
  }
  // equity curve: one point per minute at most
  const last = await q<{ t: string }>('SELECT max(t) AS t FROM equity_points WHERE account_id=$1', [id]);
  if (!last[0]?.t || Date.now() - new Date(last[0].t).getTime() >= 60000)
    await q('INSERT INTO equity_points VALUES ($1, now(), $2, $3) ON CONFLICT DO NOTHING', [id, num(a.balance), num(a.equity)]);

  return NextResponse.json({ ok: true, account_id: id, deals_added: added, max_deal: maxDeal });
}
