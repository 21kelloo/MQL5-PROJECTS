'use client';
import Link from 'next/link';
import { usePoll, usd, money, pct, cls, ago, dt, pf, Glass, Kpi, Progress, TopBar, Alerts } from '@/components/ui';
import { EquityChart, DailyBars, Spark, Ring } from '@/components/charts';

export default function Overview() {
  const { data: d, err, at } = usePoll<any>('/api/data/overview', 5000);
  if (!d) return <div className="shell"><TopBar active="overview" at={at} err={err} /><div className="empty">{err ? `Cannot load data: ${err}` : 'Loading…'}</div></div>;
  const T = d.totals, S = d.stats;
  const todayPct = T.equityUsd - T.todayUsd > 0 ? (T.todayUsd / (T.equityUsd - T.todayUsd)) * 100 : 0;
  return (
    <div className="shell">
      <TopBar active="overview" at={at} err={err} />

      <div className="grid hero">
        <Glass>
          <div className="row between">
            <div>
              <div className="label">Total portfolio equity (USD)</div>
              <div className="big">{usd(T.equityUsd)}</div>
              <div className="row" style={{ marginTop: 8 }}>
                <span className={cls(T.todayUsd)} style={{ fontWeight: 650 }}>{T.todayUsd >= 0 ? '+' : ''}{usd(T.todayUsd)} today ({pct(todayPct)})</span>
                <span className="sub">· balance {usd(T.balanceUsd)} · floating <span className={cls(T.floatingUsd)}>{usd(T.floatingUsd)}</span></span>
              </div>
            </div>
            <div className="chips">
              <span className={`chip ${T.online === T.accounts ? 'pos' : 'warn'}`}>{T.online}/{T.accounts} accounts live</span>
              <span className="chip">{T.positions} open</span>
              <span className="chip">{T.orders} pending</span>
              <span className="chip">open risk {usd(T.openRiskUsd)}</span>
            </div>
          </div>
          <div style={{ marginTop: 14 }}><EquityChart data={d.curve} height={330} fmt={v => usd(v, 0)} /></div>
          <div className="sub" style={{ marginTop: 4 }}>Last 30 days · solid = equity, dashed = balance · all accounts in USD (cent accounts ÷ 100)</div>
        </Glass>

        <div className="grid" style={{ gridTemplateRows: 'auto auto 1fr' }}>
          <div className="grid kpis" style={{ gridTemplateColumns: 'repeat(2, 1fr)' }}>
            <Kpi label="This week" value={usd(T.weekUsd)} tone={cls(T.weekUsd)} sub="closed trades, since Monday" />
            <Kpi label="This month" value={usd(T.monthUsd)} tone={cls(T.monthUsd)} sub="closed trades" />
            <Kpi label="All time" value={usd(T.allUsd)} tone={cls(T.allUsd)} sub={`${S.trades} trades`} />
            <Kpi label="Net deposits" value={usd(T.depositsUsd)} sub={T.depositsUsd > 0 ? `return ${pct((T.allUsd / T.depositsUsd) * 100)}` : 'none recorded'} />
          </div>
          <Glass title="Performance">
            <div className="row" style={{ gap: 22 }}>
              <Ring value={S.winRate} size={86} label={`${S.winRate.toFixed(0)}%`} />
              <div className="stack" style={{ flex: 1 }}>
                <div className="row between"><span className="sub">Profit factor</span><b>{pf(S.pf)}</b></div>
                <div className="row between"><span className="sub">Avg win / loss</span><b><span className="pos">{usd(S.avgWin)}</span> / <span className="neg">{usd(S.avgLoss)}</span></b></div>
                <div className="row between"><span className="sub">Expectancy / trade</span><b className={cls(S.expectancy)}>{usd(S.expectancy)}</b></div>
                <div className="row between"><span className="sub">Max drawdown (closed)</span><b className="neg">{usd(-S.maxDD)}</b></div>
                <div className="row between"><span className="sub">Net R (trades with risk tag)</span><b className={cls(S.netR)}>{S.netR.toFixed(1)} R</b></div>
              </div>
            </div>
          </Glass>
          <Glass title="Daily P&L · 30 days"><DailyBars data={d.daily} fmt={v => usd(v)} /></Glass>
        </div>
      </div>

      <div className="grid two section">
        <div>
          <div className="grid accounts">
            {d.accounts.map((a: any) => {
              const ps = a.prop.status;
              return (
                <Link key={a.id} href={`/accounts/${a.id}`} className="glass acc">
                  <div className="row between">
                    <div>
                      <div className="name">{a.label}</div>
                      <div className="meta">{a.company || a.server} · #{a.login} · {a.isReal ? 'real' : 'demo'} · {a.currency}</div>
                    </div>
                    <span className="live" title={`last update ${ago(a.lastSeen)}`}><span className={`dot ${a.online ? '' : 'off'}`} />{a.online ? 'live' : ago(a.lastSeen)}</span>
                  </div>
                  <div className="row" style={{ marginTop: 12, alignItems: 'baseline' }}>
                    <span className="mid">{money(a.equity, a.currency)}</span>
                    {a.currency !== 'USD' ? <span className="sub">≈ {usd(a.equityUsd)}</span> : null}
                  </div>
                  <div className="nums">
                    <div><div className="label">Today</div><div className={`v ${cls(a.today)}`}>{pct(a.todayPct)}</div></div>
                    <div><div className="label">Month</div><div className={`v ${cls(a.month)}`}>{money(a.month, a.currency, 0)}</div></div>
                    <div><div className="label">Open risk</div><div className="v">{a.openRiskPct.toFixed(1)}%</div></div>
                    <div><div className="label">Win rate</div><div className="v">{a.stats.winRate.toFixed(0)}%</div></div>
                    <div><div className="label">PF</div><div className="v">{pf(a.stats.pf)}</div></div>
                    <div><div className="label">Positions</div><div className="v">{a.positions}<span className="faint"> / {a.orders}</span></div></div>
                  </div>
                  {ps ? (
                    <div style={{ marginTop: 14 }} className="stack">
                      <div className="row between sub"><span>Daily loss used</span><span>{ps.dailyUsedPct.toFixed(0)}%</span></div>
                      <Progress value={ps.dailyUsedPct} />
                      <div className="row between sub"><span>Max drawdown used</span><span>{ps.ddUsedPct.toFixed(0)}%</span></div>
                      <Progress value={ps.ddUsedPct} />
                      {ps.target > 0 ? (<><div className="row between sub"><span>Target progress</span><span>{Math.max(0, ps.progressPct).toFixed(0)}%</span></div><Progress value={ps.progressPct} tone="ok" /></>) : null}
                    </div>
                  ) : null}
                </Link>
              );
            })}
            {!d.accounts.length ? <Glass><div className="empty">No accounts yet. Attach the PortfolioReporter EA in MT5 (see the README).</div></Glass> : null}
          </div>
        </div>
        <Glass title="Alerts" right={<span className="chip">{d.alerts.length}</span>}><Alerts alerts={d.alerts} /></Glass>
      </div>

      <div className="grid two section">
        <Glass title="Strategies" right={<Link href="/strategies" className="btn" style={{ fontSize: 13, padding: '5px 12px', textDecoration: 'none' }}>All →</Link>}>
          <div className="scroll"><table>
            <thead><tr><th>Strategy</th><th className="r">Trades</th><th className="r">Win %</th><th className="r">PF</th><th className="r">Net R</th><th className="r">Net USD</th><th className="r">30 days</th><th>30-day curve</th></tr></thead>
            <tbody>{d.strategies.slice(0, 12).map((s: any) => (
              <tr key={s.tag}><td><b>{s.name}</b></td><td className="r">{s.trades}</td><td className="r">{s.winRate.toFixed(0)}</td><td className="r">{pf(s.pf)}</td>
                <td className={`r ${cls(s.netR)}`}>{s.netR.toFixed(1)}</td><td className={`r ${cls(s.netUsd)}`}>{usd(s.netUsd)}</td>
                <td className={`r ${cls(s.last30)}`}>{usd(s.last30)}</td><td><Spark values={s.daily} /></td></tr>
            ))}</tbody>
          </table>{!d.strategies.length ? <div className="empty">No closed trades yet.</div> : null}</div>
        </Glass>
        <Glass title="Open positions" right={<span className="chip">{d.positions.length}</span>}>
          <div className="scroll tall"><table>
            <thead><tr><th>Account</th><th>Strategy</th><th>Symbol</th><th className="r">Lots</th><th className="r">P&L</th></tr></thead>
            <tbody>{d.positions.map((p: any, i: number) => (
              <tr key={i}><td>{p.account}</td><td>{p.strategy}</td><td>{p.type === 0 ? '▲' : '▼'} {p.symbol}</td><td className="r">{p.volume}</td>
                <td className={`r ${cls(p.profit)}`}>{money(p.profit, p.currency)}</td></tr>
            ))}</tbody>
          </table>{!d.positions.length ? <div className="empty">Flat: no open positions.</div> : null}</div>
        </Glass>
      </div>

      <Glass title="Latest closed trades" className="section">
        <div className="scroll"><table>
          <thead><tr><th>Closed</th><th>Account</th><th>Strategy</th><th>Symbol</th><th className="r">Lots</th><th className="r">Entry</th><th className="r">Exit</th><th className="r">R</th><th className="r">Net</th><th></th></tr></thead>
          <tbody>{d.recent.map((t: any, i: number) => (
            <tr key={i}><td>{dt(t.close)}</td><td>{t.account}</td><td>{t.strategy}</td><td>{t.dir > 0 ? '▲' : '▼'} {t.symbol}</td><td className="r">{t.volume}</td>
              <td className="r">{t.entry.toFixed(2)}</td><td className="r">{t.exit.toFixed(2)}</td><td className={`r ${cls(t.R ?? 0)}`}>{t.R === null ? '—' : t.R.toFixed(2)}</td>
              <td className={`r ${cls(t.net)}`}>{money(t.net, t.currency)}</td><td>{t.manualOpen || t.manualClose ? <span className="chip warn">manual</span> : null}</td></tr>
          ))}</tbody>
        </table>{!d.recent.length ? <div className="empty">No trades yet.</div> : null}</div>
      </Glass>
    </div>
  );
}
