'use client';
import Link from 'next/link';
import {
  usePoll, usd, money, pct, cls, ago, dt, pf, Glass, Kpi, Progress, TopBar, Alerts,
  nmoney, nnum, ncls, dur, HIDDEN, useRangeQuery, PeriodBar, StatList, BucketTable, Notice,
  POLL_MS,
} from '@/components/ui';
import { EquityChart, DailyBars, Spark, Ring } from '@/components/charts';

const TYPES = ['Buy', 'Sell', 'Buy limit', 'Sell limit', 'Buy stop', 'Sell stop', 'Buy stop limit', 'Sell stop limit'];

export default function AccountPage({ params }: { params: { id: string } }) {
  const { st, set, query, ready } = useRangeQuery('month');
  const { data: d, err, at } = usePoll<any>(ready ? `/api/data/account/${params.id}?${query}` : '', POLL_MS);

  if (!d) return (
    <div className="shell">
      <TopBar active="account" at={at} err={err} />
      <div className="empty">{err ? `Cannot load: ${err}` : 'Loading…'}</div>
    </div>
  );
  if (d.error || d.offline) return (
    <div className="shell">
      <TopBar active="account" at={at} err={err} headline={d.chrome?.headline} />
      <div className="empty">This account is not available.</div>
    </div>
  );

  const a = d.account, S = d.stats, C = d.chrome, cur = a.currency;
  const show = a.showMoney;
  // every money figure on this page is in the account's own currency - no conversion
  const m = (v: number | null | undefined, dd = 2) => nmoney(v, cur, dd);

  return (
    <div className="shell">
      <TopBar active="account" at={at} err={err} isAdmin={d.isAdmin} headline={C.headline} />

      <PeriodBar st={st} set={set} right={
        <div className="row" style={{ gap: 10 }}>
          <span className="chip">{d.range.label}</span>
          {a.showHistory ? (
            <a className="btn" style={{ fontSize: 13, padding: '5px 12px', textDecoration: 'none' }}
               href={`/api/export?account=${a.id}&${query}`}>Export CSV</a>
          ) : null}
          <Link className="btn" style={{ fontSize: 13, padding: '5px 12px', textDecoration: 'none' }} href={`/?${query}`}>← Portfolio</Link>
        </div>
      } />

      <div className="grid hero">
        <Glass>
          <div className="row between">
            <div>
              <div className="label">
                {a.label}
                {a.company || a.server ? ` · ${a.company || a.server}` : ''}
                {a.login ? ` · #${a.login}` : ''}
              </div>
              <div className="big">{m(a.equity)}</div>
              <div className="row" style={{ marginTop: 8 }}>
                <span className={cls(a.todayPct)} style={{ fontWeight: 650 }}>
                  {show && a.today !== null ? `${a.today >= 0 ? '+' : ''}${m(a.today)} ` : ''}today ({pct(a.todayPct)})
                </span>
                <span className="sub">· {cur}{a.equityUsd !== null && cur !== 'USD' ? ` · ≈ ${usd(a.equityUsd)} converted` : ''}</span>
              </div>
            </div>
            <div className="chips">
              <span className={`chip ${a.online ? 'pos' : 'neg'}`}>{a.online ? 'live' : `offline · ${ago(a.lastSeen)}`}</span>
              <span className="chip">{a.isReal ? 'real' : 'demo'}</span>
              {a.leverage ? <span className="chip">1:{a.leverage}</span> : null}
              {a.eaVersion ? <span className="chip">{a.eaVersion}</span> : null}
            </div>
          </div>
          <div style={{ marginTop: 14 }}>
            <EquityChart data={d.curve} height={330} fmt={v => (show ? money(v, cur, 0) : v.toFixed(1))} />
          </div>
          <div className="sub" style={{ marginTop: 4 }}>
            {d.range.label} · solid = equity, dashed = balance
            {show ? ` · in ${cur}` : ' · indexed to 100 at the start of the period'}
          </div>
        </Glass>

        <div className="grid" style={{ gridTemplateRows: 'auto auto 1fr' }}>
          <div className="grid kpis" style={{ gridTemplateColumns: 'repeat(2, 1fr)' }}>
            <Kpi label="Balance" value={m(a.balance)} sub={<>floating <span className={ncls(a.floating)}>{m(a.floating)}</span></>} />
            <Kpi label="Margin" value={m(a.margin)} sub={a.freeMargin !== null ? `free ${m(a.freeMargin, 0)}` : ''} />
            <Kpi label={d.range.label} value={m(S.net)} tone={ncls(S.net)} sub={`${S.trades} closed trades`} />
            <Kpi label="Open risk" value={m(a.openRisk)} sub={`${a.openRiskPct.toFixed(2)}% of equity`} />
          </div>

          <Glass title={`Performance · ${d.range.label}`}>
            <div className="row" style={{ gap: 22 }}>
              <Ring value={S.winRate} size={86} label={`${S.winRate.toFixed(0)}%`} />
              <div className="stack" style={{ flex: 1 }}>
                <StatList rows={[
                  ['Trades / PF', `${S.trades} / ${pf(S.pf)}`],
                  ['Net', m(S.net), ncls(S.net)],
                  ['Avg win / loss', <><span className="pos">{m(S.avgWin)}</span> / <span className="neg">{m(S.avgLoss)}</span></>],
                  ['Max drawdown', show ? m(S.maxDD === null ? null : -S.maxDD) : nnum(S.maxDDPct, 2, '%'), 'neg'],
                  ['Net R / avg R', <>{nnum(S.netR, 1)} R / {nnum(S.avgR, 2)}</>, ncls(S.netR)],
                ]} />
              </div>
            </div>
          </Glass>

          {a.propStatus ? (
            <Glass title="Prop rules">
              <div className="stack">
                <div className="row between sub"><span>Daily loss: {m(a.propStatus.dailyUsed)} of {m(a.propStatus.dailyLimit)}</span><span>{a.propStatus.dailyUsedPct.toFixed(0)}%</span></div>
                <Progress value={a.propStatus.dailyUsedPct} />
                <div className="row between sub"><span>Max drawdown: room {m(a.propStatus.roomToFloor)} (floor {m(a.propStatus.floor, 0)})</span><span>{a.propStatus.ddUsedPct.toFixed(0)}%</span></div>
                <Progress value={a.propStatus.ddUsedPct} />
                {a.propStatus.target > 0 ? (<>
                  <div className="row between sub"><span>Profit target {m(a.propStatus.target, 0)}</span><span>{Math.max(0, a.propStatus.progressPct).toFixed(0)}%</span></div>
                  <Progress value={a.propStatus.progressPct} tone="ok" />
                </>) : null}
              </div>
            </Glass>
          ) : (
            <Glass title={`P&L · ${d.range.label}`}>
              {show ? <DailyBars data={d.daily} fmt={v => money(v, cur, 0)} />
                    : <div className="empty">Money figures are not published for this account.</div>}
            </Glass>
          )}
        </div>
      </div>

      {/* ---- deep statistics ---- */}
      <Glass title="Deep analysis" className="section" right={<span className="chip">{d.range.label} · {cur}</span>}>
        {!show ? <Notice>Money figures are hidden for this account. Ratios, percentages and R-multiples are shown.</Notice> : null}
        <div className="statgrid">
          <div><div className="label">Returns</div><StatList rows={[
            ['Gross profit', m(S.grossProfit), 'pos'],
            ['Gross loss', m(S.grossLoss === null ? null : -S.grossLoss), 'neg'],
            ['Net', m(S.net), ncls(S.net)],
            ['Avg trade', m(S.avgTrade), ncls(S.avgTrade)],
            ['Best / worst', <>{m(S.best)} / {m(S.worst)}</>],
          ]} /></div>
          <div><div className="label">Win / loss</div><StatList rows={[
            ['Wins / losses', `${S.wins} / ${S.losses}`],
            ['Win rate', `${S.winRate.toFixed(2)}%`],
            ['Payoff ratio', nnum(S.payoff, 2)],
            ['Profit factor', pf(S.pf)],
            ['Breakeven trades', String(S.breakeven)],
          ]} /></div>
          <div><div className="label">Risk</div><StatList rows={[
            ['Max drawdown', m(S.maxDD === null ? null : -S.maxDD), 'neg'],
            ['Max drawdown %', nnum(S.maxDDPct, 2, '%')],
            ['Recovery factor', nnum(S.recoveryFactor, 2)],
            ['Std dev / trade', m(S.stdDev)],
            ['Kelly fraction', nnum(S.kelly, 1, '%')],
          ]} /></div>
          <div><div className="label">Quality</div><StatList rows={[
            ['SQN', nnum(S.sqn, 2)],
            ['Sharpe (annualised)', nnum(S.sharpe, 2)],
            ['Sortino (annualised)', nnum(S.sortino, 2)],
            ['Expectancy', m(S.expectancy), ncls(S.expectancy)],
            ['Net R / avg R', <>{nnum(S.netR, 1)} / {nnum(S.avgR, 2)}</>],
          ]} /></div>
          <div><div className="label">R-multiples</div><StatList rows={[
            ['Risk-tagged trades', String(S.rTrades)],
            ['Best R', nnum(S.bestR, 2, ' R')],
            ['Worst R', nnum(S.worstR, 2, ' R')],
            ['Std dev R', nnum(S.stdDevR, 2)],
            ['Largest loss % of equity', nnum(S.largestLossPct, 2, '%')],
          ]} /></div>
          <div><div className="label">Behaviour</div><StatList rows={[
            ['Best win streak', String(S.maxWinStreak)],
            ['Worst loss streak', String(S.maxLossStreak)],
            ['Current streak', S.currentStreak > 0 ? `${S.currentStreak} wins` : S.currentStreak < 0 ? `${-S.currentStreak} losses` : 'flat'],
            ['Avg hold time', dur(S.avgDurationMin)],
            ['Trades / week', nnum(S.tradesPerWeek, 1)],
          ]} /></div>
        </div>

        <div className="grid two" style={{ marginTop: 18 }}>
          <div><div className="label" style={{ marginBottom: 8 }}>By strategy</div>
            <BucketTable rows={S.byStrategy} cur={cur} showMoney={show} labelHead="Strategy" max={14} /></div>
          <div><div className="label" style={{ marginBottom: 8 }}>By symbol</div>
            <BucketTable rows={S.bySymbol} cur={cur} showMoney={show} labelHead="Symbol" max={14} /></div>
        </div>
        <div className="grid two" style={{ marginTop: 18 }}>
          <div><div className="label" style={{ marginBottom: 8 }}>By weekday</div>
            <BucketTable rows={S.byWeekday} cur={cur} showMoney={show} labelHead="Day" /></div>
          <div><div className="label" style={{ marginBottom: 8 }}>Long vs short</div>
            <BucketTable rows={S.byDirection} cur={cur} showMoney={show} labelHead="Direction" /></div>
        </div>
        <div className="grid two" style={{ marginTop: 18 }}>
          <div><div className="label" style={{ marginBottom: 8 }}>By hour opened (UTC)</div>
            <BucketTable rows={S.byHour} cur={cur} showMoney={show} labelHead="Hour" /></div>
          <div><div className="label" style={{ marginBottom: 8 }}>By month</div>
            <BucketTable rows={S.byMonth} cur={cur} showMoney={show} labelHead="Month" max={24} /></div>
        </div>
      </Glass>

      {C.showAlerts && d.alerts.length ? (
        <Glass title="Alerts" className="section"><Alerts alerts={d.alerts} /></Glass>
      ) : null}

      {a.showPositions ? (
        <div className="grid two section">
          <Glass title="Open positions" right={<span className="chip">{d.positions.length}</span>}>
            <div className="scroll"><table>
              <thead><tr><th>Strategy</th><th>Symbol</th><th className="r">Lots</th><th className="r">Open</th><th className="r">SL</th><th className="r">TP</th><th className="r">Now</th><th className="r">Risk</th><th className="r">P&L</th></tr></thead>
              <tbody>{d.positions.map((p: any) => (
                <tr key={p.ticket}>
                  <td>{p.strategy}</td><td>{p.type === 0 ? '▲' : '▼'} {p.symbol}</td><td className="r">{p.volume}</td>
                  <td className="r">{p.price_open}</td><td className={`r ${p.sl ? '' : 'warn'}`}>{p.sl || 'none'}</td>
                  <td className="r">{p.tp || '—'}</td><td className="r">{p.price_current}</td>
                  <td className="r">{m(p.risk)}</td><td className={`r ${ncls(p.profit)}`}>{m(p.profit)}</td>
                </tr>
              ))}</tbody>
            </table>{!d.positions.length ? <div className="empty">No open positions.</div> : null}</div>
          </Glass>
          <Glass title="Pending orders" right={<span className="chip">{d.orders.length}</span>}>
            <div className="scroll tall"><table>
              <thead><tr><th>Strategy</th><th>Type</th><th>Symbol</th><th className="r">Lots</th><th className="r">Price</th><th className="r">SL</th></tr></thead>
              <tbody>{d.orders.map((o: any) => (
                <tr key={o.ticket}><td>{o.strategy}</td><td>{TYPES[o.type] || o.type}</td><td>{o.symbol}</td>
                  <td className="r">{o.volume}</td><td className="r">{o.price}</td><td className="r">{o.sl || '—'}</td></tr>
              ))}</tbody>
            </table>{!d.orders.length ? <div className="empty">No pending orders.</div> : null}</div>
          </Glass>
        </div>
      ) : null}

      {a.showHistory ? (
        <Glass title={`Trade history · ${d.range.label}`} className="section"
               right={<span className="chip">{d.trades.length} of {d.tradeCount}</span>}>
          <div className="scroll tall"><table>
            <thead><tr><th>Opened</th><th>Closed</th><th>Strategy</th><th>Symbol</th><th className="r">Lots</th><th className="r">Entry</th><th className="r">Exit</th><th className="r">Risk</th><th className="r">R</th><th className="r">Net</th><th></th></tr></thead>
            <tbody>{d.trades.map((t: any) => (
              <tr key={t.position_id}>
                <td>{dt(t.open)}</td><td>{dt(t.close)}</td><td>{t.strategy}</td>
                <td>{t.dir > 0 ? '▲' : '▼'} {t.symbol}</td><td className="r">{t.volume}</td>
                <td className="r">{t.entry.toFixed(3)}</td><td className="r">{t.exit.toFixed(3)}</td>
                <td className="r">{t.risk ? m(t.risk) : '—'}</td>
                <td className={`r ${cls(t.R ?? 0)}`}>{t.R === null ? '—' : t.R.toFixed(2)}</td>
                <td className={`r ${ncls(t.net)}`}>{m(t.net)}</td>
                <td>{t.manualOpen ? <span className="chip warn">manual open</span> : t.manualClose ? <span className="chip warn">closed by hand</span> : null}</td>
              </tr>
            ))}</tbody>
          </table>{!d.trades.length ? <div className="empty">No closed trades in this period.</div> : null}</div>
          {d.tradeCount > d.trades.length ? (
            <div className="sub" style={{ marginTop: 10 }}>
              Showing the latest {d.trades.length} of {d.tradeCount}. Narrow the date range, or export the CSV for the full set.
            </div>
          ) : null}
        </Glass>
      ) : (
        <Notice>Trade history is not published for this account.</Notice>
      )}

      <div className="sub faint" style={{ margin: '26px 0 10px', fontSize: 12, lineHeight: 1.6, maxWidth: 820 }}>
        {C.disclaimer}
      </div>
    </div>
  );
}
