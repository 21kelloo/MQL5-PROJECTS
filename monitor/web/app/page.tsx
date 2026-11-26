'use client';
import Link from 'next/link';
import {
  usePoll, usd, money, pct, cls, ago, dt, pf, Glass, Kpi, Progress, TopBar, Alerts,
  nmoney, nusd, nnum, ncls, dur, HIDDEN, useRangeQuery, PeriodBar, StatList, BucketTable, Notice,
  POLL_MS,
} from '@/components/ui';
import { EquityChart, DailyBars, Spark, Ring } from '@/components/charts';

export default function Overview() {
  const { st, set, query, ready } = useRangeQuery('month');
  const { data: d, err, at } = usePoll<any>(ready ? `/api/data/overview?${query}` : '', POLL_MS);

  if (!d) return (
    <div className="shell">
      <TopBar active="overview" at={at} err={err} />
      <div className="empty">{err ? `Cannot load data: ${err}` : 'Loading…'}</div>
    </div>
  );

  if (d.offline) return (
    <div className="shell">
      <TopBar active="overview" at={at} err={err} headline={d.chrome?.headline} />
      <div className="empty">This page is currently switched off.</div>
    </div>
  );

  const T = d.totals, S = d.stats, C = d.chrome;
  const showT = T.showMoney;
  const cur = T.byCurrency || [];
  const todayBase = showT && T.equityUsd !== null && T.todayUsd !== null ? T.equityUsd - T.todayUsd : 0;
  const todayPct = todayBase > 0 ? (T.todayUsd / todayBase) * 100 : 0;

  return (
    <div className="shell">
      <TopBar active="overview" at={at} err={err} isAdmin={d.isAdmin} headline={C.headline} />

      <PeriodBar st={st} set={set} right={
        <span className="chip">{d.range.label}</span>
      } />

      {!d.accounts.length ? (
        <Notice>
          {d.isAdmin
            ? 'No accounts are public yet. Open Admin and switch on the ones you want visitors to see.'
            : 'Nothing has been published yet.'}
        </Notice>
      ) : null}

      <div className="grid hero">
        <Glass>
          <div className="row between">
            <div>
              <div className="label">
                {showT ? 'Total portfolio equity (converted to USD)' : 'Portfolio'}
              </div>
              <div className="big">{showT ? usd(T.equityUsd) : HIDDEN}</div>
              {showT ? (
                <div className="row" style={{ marginTop: 8 }}>
                  <span className={ncls(T.todayUsd)} style={{ fontWeight: 650 }}>
                    {(T.todayUsd ?? 0) >= 0 ? '+' : ''}{nusd(T.todayUsd)} today ({pct(todayPct)})
                  </span>
                  <span className="sub">
                    · balance {nusd(T.balanceUsd)} · floating <span className={ncls(T.floatingUsd)}>{nusd(T.floatingUsd)}</span>
                  </span>
                </div>
              ) : <div className="sub" style={{ marginTop: 8 }}>Money figures are not published.</div>}

              {/* exact per-currency truth: nothing is converted here */}
              {cur.length ? (
                <div className="row" style={{ marginTop: 10, flexWrap: 'wrap', gap: 10 }}>
                  {cur.map((c: any) => (
                    <span className="chip" key={c.currency} title={`${c.accounts} account(s) in ${c.currency}`}>
                      {money(c.equity, c.currency, 2)}
                      {c.accounts > 1 ? <span className="faint"> ×{c.accounts}</span> : null}
                    </span>
                  ))}
                </div>
              ) : null}
            </div>
            <div className="chips">
              <span className={`chip ${T.online === T.accounts ? 'pos' : 'warn'}`}>{T.online}/{T.accounts} live</span>
              <span className="chip">{T.positions} open</span>
              <span className="chip">{T.orders} pending</span>
              {showT ? <span className="chip">open risk {nusd(T.openRiskUsd)}</span> : null}
            </div>
          </div>
          <div style={{ marginTop: 14 }}>
            <EquityChart data={d.curve} height={330} fmt={v => (showT ? usd(v, 0) : v.toFixed(1))} />
          </div>
          <div className="sub" style={{ marginTop: 4 }}>
            {d.range.label} · solid = equity, dashed = balance
            {showT ? ' · all accounts converted to USD (cent accounts ÷ 100)' : ' · indexed to 100 at the start of the period'}
          </div>
        </Glass>

        <div className="grid" style={{ gridTemplateRows: 'auto auto 1fr' }}>
          <div className="grid kpis" style={{ gridTemplateColumns: 'repeat(2, 1fr)' }}>
            <Kpi label={d.range.label} value={nusd(T.rangeNetUsd)} tone={ncls(T.rangeNetUsd)} sub={`${S.trades} closed trades`} />
            <Kpi label="Win rate" value={`${S.winRate.toFixed(1)}%`} sub={`${S.wins}W / ${S.losses}L`} />
            <Kpi label="Profit factor" value={pf(S.pf)} sub={S.payoff ? `payoff ${S.payoff.toFixed(2)}` : '—'} />
            <Kpi label="Net deposits" value={nusd(T.depositsUsd)}
                 sub={showT && T.depositsUsd ? `return ${pct(((T.rangeNetUsd ?? 0) / T.depositsUsd) * 100)}` : 'not published'} />
          </div>

          <Glass title="Performance">
            <div className="row" style={{ gap: 22 }}>
              <Ring value={S.winRate} size={86} label={`${S.winRate.toFixed(0)}%`} />
              <div className="stack" style={{ flex: 1 }}>
                <StatList rows={[
                  ['Expectancy / trade', nusd(S.expectancy), ncls(S.expectancy)],
                  ['Avg win / loss', <><span className="pos">{nusd(S.avgWin)}</span> / <span className="neg">{nusd(S.avgLoss)}</span></>],
                  ['Max drawdown', S.maxDD === null ? nnum(S.maxDDPct, 2, '%') : usd(-S.maxDD), 'neg'],
                  ['Net R', nnum(S.netR, 1, ' R'), ncls(S.netR)],
                ]} />
              </div>
            </div>
          </Glass>

          <Glass title={`P&L · ${d.range.label}`}>
            {showT ? <DailyBars data={d.daily} fmt={v => usd(v)} />
                   : <div className="empty">Money figures are not published.</div>}
          </Glass>
        </div>
      </div>

      {/* ---- deep portfolio statistics ---- */}
      <Glass title="Portfolio analysis" className="section" right={<span className="chip">{d.range.label}</span>}>
        <div className="statgrid">
          <div><div className="label">Returns</div><StatList rows={[
            ['Gross profit', nusd(S.grossProfit), 'pos'],
            ['Gross loss', nusd(S.grossLoss === null ? null : -S.grossLoss), 'neg'],
            ['Net', nusd(S.net), ncls(S.net)],
            ['Best / worst trade', <>{nusd(S.best)} / {nusd(S.worst)}</>],
            ['Avg trade', nusd(S.avgTrade), ncls(S.avgTrade)],
          ]} /></div>
          <div><div className="label">Risk</div><StatList rows={[
            ['Max drawdown', nusd(S.maxDD === null ? null : -S.maxDD), 'neg'],
            ['Max drawdown %', nnum(S.maxDDPct, 2, '%')],
            ['Recovery factor', nnum(S.recoveryFactor, 2)],
            ['Std dev / trade', nusd(S.stdDev)],
            ['Kelly fraction', nnum(S.kelly, 1, '%')],
          ]} /></div>
          <div><div className="label">Quality</div><StatList rows={[
            ['SQN (system quality)', nnum(S.sqn, 2)],
            ['Sharpe (annualised)', nnum(S.sharpe, 2)],
            ['Sortino (annualised)', nnum(S.sortino, 2)],
            ['Payoff ratio', nnum(S.payoff, 2)],
            ['Avg R', nnum(S.avgR, 2, ' R')],
          ]} /></div>
          <div><div className="label">Behaviour</div><StatList rows={[
            ['Win streak (best)', String(S.maxWinStreak)],
            ['Loss streak (worst)', String(S.maxLossStreak)],
            ['Current streak', S.currentStreak > 0 ? `${S.currentStreak} wins` : S.currentStreak < 0 ? `${-S.currentStreak} losses` : 'flat'],
            ['Avg hold time', dur(S.avgDurationMin)],
            ['Win / loss hold', <>{dur(S.avgWinDurationMin)} / {dur(S.avgLossDurationMin)}</>],
          ]} /></div>
          <div><div className="label">Activity</div><StatList rows={[
            ['Trading days', String(S.tradingDays)],
            ['Trades / day', nnum(S.tradesPerDay, 1)],
            ['Trades / week', nnum(S.tradesPerWeek, 1)],
            ['First trade', S.firstTrade ? dt(S.firstTrade) : HIDDEN],
            ['Last trade', S.lastTrade ? dt(S.lastTrade) : HIDDEN],
          ]} /></div>
          <div><div className="label">R distribution</div><StatList rows={
            S.rHistogram.filter((r: any) => r.n > 0).length
              ? S.rHistogram.map((r: any) => [r.bucket, String(r.n)] as [string, string])
              : [['No risk-tagged trades', HIDDEN] as [string, string]]
          } /></div>
        </div>

        <div className="grid two" style={{ marginTop: 18 }}>
          <div><div className="label" style={{ marginBottom: 8 }}>By symbol</div>
            <BucketTable rows={S.bySymbol} showMoney={showT} labelHead="Symbol" max={12} /></div>
          <div><div className="label" style={{ marginBottom: 8 }}>By weekday</div>
            <BucketTable rows={S.byWeekday} showMoney={showT} labelHead="Day" /></div>
        </div>
        <div className="grid two" style={{ marginTop: 18 }}>
          <div><div className="label" style={{ marginBottom: 8 }}>Long vs short</div>
            <BucketTable rows={S.byDirection} showMoney={showT} labelHead="Direction" /></div>
          <div><div className="label" style={{ marginBottom: 8 }}>By month</div>
            <BucketTable rows={S.byMonth} showMoney={showT} labelHead="Month" max={18} /></div>
        </div>
      </Glass>

      {/* ---- accounts ---- */}
      <div className="grid two section">
        <div>
          <div className="grid accounts">
            {d.accounts.map((a: any) => (
              <Link key={a.id} href={`/accounts/${a.id}?${query}`} className="glass acc">
                <div className="row between">
                  <div>
                    <div className="name">{a.label}</div>
                    <div className="meta">
                      {a.company || a.server || 'broker hidden'}
                      {a.login ? ` · #${a.login}` : ''} · {a.isReal ? 'real' : 'demo'} · {a.currency}
                    </div>
                  </div>
                  <span className="live" title={`last update ${ago(a.lastSeen)}`}>
                    <span className={`dot ${a.online ? '' : 'off'}`} />{a.online ? 'live' : ago(a.lastSeen)}
                  </span>
                </div>
                <div className="row" style={{ marginTop: 12, alignItems: 'baseline' }}>
                  {/* native currency, exactly as the terminal reports it */}
                  <span className="mid">{nmoney(a.equity, a.currency)}</span>
                </div>
                <div className="nums">
                  <div><div className="label">Today</div><div className={`v ${cls(a.todayPct)}`}>{pct(a.todayPct)}</div></div>
                  <div><div className="label">{d.range.label}</div><div className={`v ${ncls(a.month)}`}>{nmoney(a.month, a.currency, 0)}</div></div>
                  <div><div className="label">Open risk</div><div className="v">{a.openRiskPct.toFixed(1)}%</div></div>
                  <div><div className="label">Win rate</div><div className="v">{a.winRate.toFixed(0)}%</div></div>
                  <div><div className="label">PF</div><div className="v">{pf(a.pf)}</div></div>
                  <div><div className="label">Positions</div><div className="v">{a.positions ?? HIDDEN}<span className="faint"> / {a.orders ?? HIDDEN}</span></div></div>
                </div>
                {a.prop ? (
                  <div style={{ marginTop: 14 }} className="stack">
                    <div className="row between sub"><span>Daily loss used</span><span>{a.prop.dailyUsedPct.toFixed(0)}%</span></div>
                    <Progress value={a.prop.dailyUsedPct} />
                    <div className="row between sub"><span>Max drawdown used</span><span>{a.prop.ddUsedPct.toFixed(0)}%</span></div>
                    <Progress value={a.prop.ddUsedPct} />
                    {a.prop.target > 0 ? (<>
                      <div className="row between sub"><span>Target progress</span><span>{Math.max(0, a.prop.progressPct).toFixed(0)}%</span></div>
                      <Progress value={a.prop.progressPct} tone="ok" />
                    </>) : null}
                  </div>
                ) : null}
              </Link>
            ))}
          </div>
        </div>
        {C.showAlerts ? (
          <Glass title="Alerts" right={<span className="chip">{d.alerts.length}</span>}><Alerts alerts={d.alerts} /></Glass>
        ) : (
          <Glass title="About">
            <div className="stack">
              <div className="sub">{C.sub}</div>
              <div className="sub faint" style={{ fontSize: 12, lineHeight: 1.6 }}>{C.disclaimer}</div>
            </div>
          </Glass>
        )}
      </div>

      {/* ---- strategies + positions ---- */}
      {C.showStrategies || d.positions.length ? (
        <div className="grid two section">
          {C.showStrategies ? (
            <Glass title="Strategies" right={<Link href={`/strategies?${query}`} className="btn" style={{ fontSize: 13, padding: '5px 12px', textDecoration: 'none' }}>All →</Link>}>
              <div className="scroll"><table>
                <thead><tr><th>Strategy</th><th className="r">Trades</th><th className="r">Win %</th><th className="r">PF</th><th className="r">Net R</th><th className="r">Net</th><th>Curve</th></tr></thead>
                <tbody>{d.strategies.slice(0, 12).map((s: any) => (
                  <tr key={s.tag}>
                    <td><b>{s.name}</b></td><td className="r">{s.trades}</td><td className="r">{s.winRate.toFixed(0)}</td>
                    <td className="r">{pf(s.pf)}</td><td className={`r ${cls(s.netR)}`}>{s.netR.toFixed(1)}</td>
                    <td className={`r ${ncls(s.netUsd)}`}>{nusd(s.netUsd)}</td><td><Spark values={s.daily} /></td>
                  </tr>
                ))}</tbody>
              </table>{!d.strategies.length ? <div className="empty">No closed trades in this period.</div> : null}</div>
            </Glass>
          ) : null}
          <Glass title="Open positions" right={<span className="chip">{d.positions.length}</span>}>
            <div className="scroll tall"><table>
              <thead><tr><th>Account</th><th>Strategy</th><th>Symbol</th><th className="r">Lots</th><th className="r">P&L</th></tr></thead>
              <tbody>{d.positions.map((p: any, i: number) => (
                <tr key={i}><td>{p.account}</td><td>{p.strategy}</td><td>{p.type === 0 ? '▲' : '▼'} {p.symbol}</td>
                  <td className="r">{p.volume}</td><td className={`r ${ncls(p.profit)}`}>{nmoney(p.profit, p.currency)}</td></tr>
              ))}</tbody>
            </table>{!d.positions.length ? <div className="empty">Flat: no open positions.</div> : null}</div>
          </Glass>
        </div>
      ) : null}

      {d.recent.length ? (
        <Glass title={`Closed trades · ${d.range.label}`} className="section">
          <div className="scroll"><table>
            <thead><tr><th>Closed</th><th>Account</th><th>Strategy</th><th>Symbol</th><th className="r">Lots</th><th className="r">Entry</th><th className="r">Exit</th><th className="r">R</th><th className="r">Net</th><th></th></tr></thead>
            <tbody>{d.recent.map((t: any, i: number) => (
              <tr key={i}>
                <td>{dt(t.close)}</td><td>{t.account}</td><td>{t.strategy}</td>
                <td>{t.dir > 0 ? '▲' : '▼'} {t.symbol}</td><td className="r">{t.volume}</td>
                <td className="r">{t.entry.toFixed(2)}</td><td className="r">{t.exit.toFixed(2)}</td>
                <td className={`r ${cls(t.R ?? 0)}`}>{t.R === null ? '—' : t.R.toFixed(2)}</td>
                <td className={`r ${ncls(t.net)}`}>{nmoney(t.net, t.currency)}</td>
                <td>{t.manualOpen || t.manualClose ? <span className="chip warn">manual</span> : null}</td>
              </tr>
            ))}</tbody>
          </table></div>
        </Glass>
      ) : null}

      <div className="sub faint" style={{ margin: '26px 0 10px', fontSize: 12, lineHeight: 1.6, maxWidth: 820 }}>
        {C.disclaimer}
      </div>
    </div>
  );
}
