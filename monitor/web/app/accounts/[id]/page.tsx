'use client';
import { usePoll, usd, money, pct, cls, ago, dt, pf, Glass, Kpi, Progress, TopBar, Alerts } from '@/components/ui';
import { EquityChart, DailyBars, Spark, Ring } from '@/components/charts';

const TYPES = ['Buy', 'Sell', 'Buy limit', 'Sell limit', 'Buy stop', 'Sell stop', 'Buy stop limit', 'Sell stop limit'];

export default function AccountPage({ params }: { params: { id: string } }) {
  const { data: d, err, at } = usePoll<any>(`/api/data/account/${params.id}`, 5000);
  if (!d) return <div className="shell"><TopBar active="account" at={at} err={err} /><div className="empty">{err ? `Cannot load: ${err}` : 'Loading…'}</div></div>;
  const a = d.account, cur = a.currency, S = d.stats, ps = a.propStatus;
  const m = (v: number, dd = 2) => money(v, cur, dd);
  const todayPct = a.dayStartEquity > 0 ? (a.today / a.dayStartEquity) * 100 : 0;
  return (
    <div className="shell">
      <TopBar active="account" at={at} err={err} />
      <div className="grid hero">
        <Glass>
          <div className="row between">
            <div>
              <div className="label">{a.label} · {a.company || a.server} · #{a.login}</div>
              <div className="big">{m(a.equity)}</div>
              <div className="row" style={{ marginTop: 8 }}>
                <span className={cls(a.today)} style={{ fontWeight: 650 }}>{a.today >= 0 ? '+' : ''}{m(a.today)} today ({pct(todayPct)})</span>
                {cur !== 'USD' ? <span className="sub">≈ {usd(a.equity * a.usdRate)}</span> : null}
              </div>
            </div>
            <div className="chips">
              <span className={`chip ${a.online ? 'pos' : 'neg'}`}>{a.online ? 'live' : `offline · ${ago(a.lastSeen)}`}</span>
              <span className="chip">{a.isReal ? 'real' : 'demo'}</span><span className="chip">1:{a.leverage}</span>
              {a.eaVersion ? <span className="chip">{a.eaVersion}</span> : null}
            </div>
          </div>
          <div style={{ marginTop: 14 }}><EquityChart data={d.curve} height={330} fmt={v => usd(v, 0)} /></div>
          <div className="sub">Last 90 days, in USD</div>
        </Glass>
        <div className="grid" style={{ gridTemplateRows: 'auto auto 1fr' }}>
          <div className="grid kpis" style={{ gridTemplateColumns: 'repeat(2, 1fr)' }}>
            <Kpi label="Balance" value={m(a.balance)} sub={<>floating <span className={cls(a.floating)}>{m(a.floating)}</span></>} />
            <Kpi label="Margin" value={m(a.margin)} sub={`free ${m(a.freeMargin, 0)}`} />
            <Kpi label="Last 7 days" value={m(d.week)} tone={cls(d.week)} sub={`30 days ${m(d.month, 0)}`} />
            <Kpi label="Open risk" value={m(a.openRisk)} sub={a.equity > 0 ? `${((a.openRisk / a.equity) * 100).toFixed(2)}% of equity` : ''} />
          </div>
          <Glass title="Performance (all time)">
            <div className="row" style={{ gap: 22 }}>
              <Ring value={S.winRate} size={86} label={`${S.winRate.toFixed(0)}%`} />
              <div className="stack" style={{ flex: 1 }}>
                <div className="row between"><span className="sub">Trades / PF</span><b>{S.trades} / {pf(S.pf)}</b></div>
                <div className="row between"><span className="sub">Net</span><b className={cls(S.net)}>{m(S.net)}</b></div>
                <div className="row between"><span className="sub">Avg win / loss</span><b><span className="pos">{m(S.avgWin)}</span> / <span className="neg">{m(S.avgLoss)}</span></b></div>
                <div className="row between"><span className="sub">Max drawdown (closed)</span><b className="neg">{m(-S.maxDD)}</b></div>
                <div className="row between"><span className="sub">Net R / avg R</span><b className={cls(S.netR)}>{S.netR.toFixed(1)} R / {S.avgR === null ? '—' : S.avgR.toFixed(2)}</b></div>
              </div>
            </div>
          </Glass>
          {ps ? (
            <Glass title="Prop rules">
              <div className="stack">
                <div className="row between sub"><span>Daily loss: {m(ps.dailyUsed)} of {m(ps.dailyLimit)}</span><span>{ps.dailyUsedPct.toFixed(0)}%</span></div><Progress value={ps.dailyUsedPct} />
                <div className="row between sub"><span>Max drawdown: room {m(ps.roomToFloor)} (floor {m(ps.floor, 0)})</span><span>{ps.ddUsedPct.toFixed(0)}%</span></div><Progress value={ps.ddUsedPct} />
                {ps.target > 0 ? (<><div className="row between sub"><span>Profit target {m(ps.target, 0)}</span><span>{Math.max(0, ps.progressPct).toFixed(0)}%</span></div><Progress value={ps.progressPct} tone="ok" /></>) : null}
              </div>
            </Glass>
          ) : <Glass title="Daily P&L · 30 days"><DailyBars data={d.daily} fmt={v => usd(v)} /></Glass>}
        </div>
      </div>

      <div className="grid two section">
        <Glass title="Strategies on this account">
          <div className="scroll"><table>
            <thead><tr><th>Strategy</th><th className="r">Trades</th><th className="r">Win %</th><th className="r">PF</th><th className="r">Net R</th><th className="r">Net</th><th className="r">30 days</th><th>Curve</th></tr></thead>
            <tbody>{d.strategies.map((s: any) => (
              <tr key={s.tag}><td><b>{s.name}</b></td><td className="r">{s.trades}</td><td className="r">{s.winRate.toFixed(0)}</td><td className="r">{pf(s.pf)}</td>
                <td className={`r ${cls(s.netR)}`}>{s.netR.toFixed(1)}</td><td className={`r ${cls(s.net)}`}>{m(s.net)}</td>
                <td className={`r ${cls(s.last30)}`}>{usd(s.last30)}</td><td><Spark values={s.daily} /></td></tr>
            ))}</tbody>
          </table>{!d.strategies.length ? <div className="empty">No closed trades yet.</div> : null}</div>
        </Glass>
        <Glass title="Alerts"><Alerts alerts={d.alerts} /></Glass>
      </div>

      <div className="grid two section">
        <Glass title="Open positions" right={<span className="chip">{d.positions.length}</span>}>
          <div className="scroll"><table>
            <thead><tr><th>Strategy</th><th>Symbol</th><th className="r">Lots</th><th className="r">Open</th><th className="r">SL</th><th className="r">TP</th><th className="r">Now</th><th className="r">Risk</th><th className="r">P&L</th></tr></thead>
            <tbody>{d.positions.map((p: any) => (
              <tr key={p.ticket}><td>{p.strategy}</td><td>{p.type === 0 ? '▲' : '▼'} {p.symbol}</td><td className="r">{p.volume}</td><td className="r">{p.price_open}</td>
                <td className={`r ${p.sl ? '' : 'warn'}`}>{p.sl || 'none'}</td><td className="r">{p.tp || '—'}</td><td className="r">{p.price_current}</td>
                <td className="r">{m(p.risk)}</td><td className={`r ${cls(p.profit)}`}>{m(p.profit)}</td></tr>
            ))}</tbody>
          </table>{!d.positions.length ? <div className="empty">No open positions.</div> : null}</div>
        </Glass>
        <Glass title="Pending orders" right={<span className="chip">{d.orders.length}</span>}>
          <div className="scroll tall"><table>
            <thead><tr><th>Strategy</th><th>Type</th><th>Symbol</th><th className="r">Lots</th><th className="r">Price</th><th className="r">SL</th></tr></thead>
            <tbody>{d.orders.map((o: any) => (
              <tr key={o.ticket}><td>{o.strategy}</td><td>{TYPES[o.type] || o.type}</td><td>{o.symbol}</td><td className="r">{o.volume}</td><td className="r">{o.price}</td><td className="r">{o.sl || '—'}</td></tr>
            ))}</tbody>
          </table>{!d.orders.length ? <div className="empty">No pending orders.</div> : null}</div>
        </Glass>
      </div>

      <Glass title="Trade history" className="section" right={<span className="chip">{d.trades.length} shown</span>}>
        <div className="scroll tall"><table>
          <thead><tr><th>Opened</th><th>Closed</th><th>Strategy</th><th>Symbol</th><th className="r">Lots</th><th className="r">Entry</th><th className="r">Exit</th><th className="r">Risk</th><th className="r">R</th><th className="r">Net</th><th></th></tr></thead>
          <tbody>{d.trades.map((t: any) => (
            <tr key={t.position_id}><td>{dt(t.open)}</td><td>{dt(t.close)}</td><td>{t.strategy}</td><td>{t.dir > 0 ? '▲' : '▼'} {t.symbol}</td><td className="r">{t.volume}</td>
              <td className="r">{t.entry.toFixed(3)}</td><td className="r">{t.exit.toFixed(3)}</td><td className="r">{t.risk ? m(t.risk) : '—'}</td>
              <td className={`r ${cls(t.R ?? 0)}`}>{t.R === null ? '—' : t.R.toFixed(2)}</td><td className={`r ${cls(t.net)}`}>{m(t.net)}</td>
              <td>{t.manualOpen ? <span className="chip warn">manual open</span> : t.manualClose ? <span className="chip warn">closed by hand</span> : null}</td></tr>
          ))}</tbody>
        </table>{!d.trades.length ? <div className="empty">No closed trades yet.</div> : null}</div>
      </Glass>
    </div>
  );
}
