'use client';
import { usePoll, cls, ncls, dt, pf, nusd, nnum, Glass, TopBar, useRangeQuery, PeriodBar, Notice, POLL_MS } from '@/components/ui';
import { Spark } from '@/components/charts';

export default function Strategies() {
  const { st, set, query, ready } = useRangeQuery('month');
  const { data: d, err, at } = usePoll<any>(ready ? `/api/data/overview?${query}` : '', POLL_MS);

  return (
    <div className="shell">
      <TopBar active="strategies" at={at} err={err} isAdmin={d?.isAdmin} headline={d?.chrome?.headline} />
      {!d ? <div className="empty">{err ? `Cannot load: ${err}` : 'Loading…'}</div> : d.offline ? (
        <div className="empty">This page is currently switched off.</div>
      ) : (
        <>
          <PeriodBar st={st} set={set} right={<span className="chip">{d.range.label}</span>} />

          {!d.chrome.showStrategies ? (
            <Notice>
              {d.isAdmin
                ? 'The strategy breakdown is not published. Turn it on in Admin to show it to visitors.'
                : 'The strategy breakdown is not published.'}
            </Notice>
          ) : null}

          {d.strategies.length ? (
            <>
              <div className="grid three">
                {d.strategies.slice(0, 3).map((s: any) => (
                  <Glass key={s.tag}>
                    <div className="label">Top: {s.name}</div>
                    <div className={`mid ${ncls(s.netUsd)}`} style={{ marginTop: 6 }}>{nusd(s.netUsd)}</div>
                    <div className="row between" style={{ marginTop: 8 }}>
                      <span className="sub">{s.trades} trades · {s.winRate.toFixed(0)}% win · PF {pf(s.pf)}</span>
                      <Spark values={s.daily} />
                    </div>
                  </Glass>
                ))}
              </div>

              <Glass title={`Every strategy, all published accounts · ${d.range.label}`} className="section">
                <div className="scroll"><table>
                  <thead><tr>
                    <th>Strategy</th><th className="r">Trades</th><th className="r">Win %</th><th className="r">PF</th>
                    <th className="r">Avg win</th><th className="r">Avg loss</th><th className="r">Net R</th><th className="r">Avg R</th>
                    <th className="r">Max DD</th><th className="r">Net</th><th className="r">30 d</th><th>30-day curve</th><th>Last trade</th>
                    {d.isAdmin ? <th>By account</th> : null}
                  </tr></thead>
                  <tbody>{d.strategies.map((s: any) => (
                    <tr key={s.tag}>
                      <td><b>{s.name}</b><div className="faint" style={{ fontSize: 11 }}>{s.tag}</div></td>
                      <td className="r">{s.trades}</td><td className="r">{s.winRate.toFixed(0)}</td><td className="r">{pf(s.pf)}</td>
                      <td className="r pos">{nusd(s.avgWin)}</td><td className="r neg">{nusd(s.avgLoss)}</td>
                      <td className={`r ${cls(s.netR)}`}>{s.netR.toFixed(1)}</td>
                      <td className="r">{nnum(s.avgR, 2)}</td>
                      <td className="r neg">{nusd(s.maxDD === null ? null : -s.maxDD)}</td>
                      <td className={`r ${ncls(s.netUsd)}`}><b>{nusd(s.netUsd)}</b></td>
                      <td className={`r ${ncls(s.last30)}`}>{nusd(s.last30)}</td>
                      <td><Spark values={s.daily} /></td>
                      <td className="sub">{dt(s.lastTrade)}</td>
                      {d.isAdmin ? (
                        <td><div className="chips">{s.accounts.map((x: any) => (
                          <span key={x.label} className={`chip ${x.netUsd >= 0 ? 'pos' : 'neg'}`}>{x.label} {nusd(x.netUsd, 0)}</span>
                        ))}</div></td>
                      ) : null}
                    </tr>
                  ))}</tbody>
                </table></div>
                <p className="sub" style={{ marginTop: 12 }}>
                  Money columns are converted to USD so strategies can be compared across accounts in different currencies;
                  per-account figures on each account page stay in that account&apos;s own currency.
                  R uses the risk the EA wrote in the order comment (r=…).
                </p>
              </Glass>
            </>
          ) : (
            <div className="empty">No closed trades in this period.</div>
          )}

          <div className="sub faint" style={{ margin: '26px 0 10px', fontSize: 12, lineHeight: 1.6, maxWidth: 820 }}>
            {d.chrome.disclaimer}
          </div>
        </>
      )}
    </div>
  );
}
