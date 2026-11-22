'use client';
import { useCallback, useEffect, useState } from 'react';
import Link from 'next/link';
import { Glass, TopBar, money, ago, Notice, pf } from '@/components/ui';

/* ---------- small controls ---------- */

function Switch({ on, onChange, label, title }:
  { on: boolean; onChange: (v: boolean) => void; label: string; title?: string }) {
  return (
    <label className={`switch ${on ? 'on' : ''}`} title={title}>
      <input type="checkbox" checked={on} onChange={e => onChange(e.target.checked)} />
      <span className="track" />
      <span>{label}</span>
    </label>
  );
}

function Field({ label, children }: { label: string; children: React.ReactNode }) {
  return <div className="field"><span>{label}</span>{children}</div>;
}

/* ---------- page ---------- */

interface AdmAccount {
  id: number; realLabel: string; realName: string; login: number; server: string; company: string;
  currency: string; isReal: boolean; equity: number; balance: number; lastSeen: string | null;
  online: boolean; closedTrades: number; hasProp: boolean;
  override: {
    alias: string | null; visible: boolean; showMoney: boolean; showHistory: boolean;
    showPositions: boolean; showProp: boolean; showBroker: boolean; archived: boolean; sortOrder: number;
  };
}

export default function Admin() {
  const [d, setD] = useState<any>(null);
  const [err, setErr] = useState<string | null>(null);
  const [saved, setSaved] = useState<string>('');
  const [settings, setSettings] = useState<Record<string, string>>({});

  const load = useCallback(async () => {
    try {
      const r = await fetch('/api/admin/state', { cache: 'no-store' });
      if (r.status === 401) { window.location.href = '/login'; return; }
      if (!r.ok) throw new Error(`HTTP ${r.status}`);
      const j = await r.json();
      setD(j); setSettings(j.settings); setErr(null);
    } catch (e: any) { setErr(e.message || 'error'); }
  }, []);

  useEffect(() => { load(); }, [load]);

  const flash = (m: string) => { setSaved(m); setTimeout(() => setSaved(''), 2200); };

  // Optimistic: flip it locally, persist, then reload so the list reflects the server.
  const patchAccount = async (id: number, patch: any) => {
    setD((prev: any) => prev && ({
      ...prev,
      accounts: prev.accounts.map((a: AdmAccount) => a.id === id ? { ...a, override: { ...a.override, ...patch } } : a),
    }));
    const r = await fetch(`/api/admin/account/${id}`, {
      method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(patch),
    });
    if (!r.ok) { flash('Save failed'); load(); return; }
    flash('Saved');
  };

  const saveSettings = async (patch: Record<string, any>) => {
    const r = await fetch('/api/admin/settings', {
      method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(patch),
    });
    if (!r.ok) { flash('Save failed'); return; }
    const j = await r.json();
    setSettings(j.settings); flash('Saved');
  };

  const patchStrategy = async (tag: string, patch: any) => {
    const r = await fetch('/api/admin/strategy', {
      method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ tag, ...patch }),
    });
    if (!r.ok) { flash('Save failed'); return; }
    flash('Saved'); load();
  };

  const removeAccount = async (a: AdmAccount, purge: boolean) => {
    const what = purge
      ? `PERMANENTLY DELETE "${a.realLabel}" and all ${a.closedTrades} trades, positions and equity history?\n\nThis cannot be undone. The EA will recreate the account on its next push and backfill history again.`
      : `Archive "${a.realLabel}"? It disappears from the public site and the account list, but all data is kept.`;
    if (!window.confirm(what)) return;
    const r = await fetch(`/api/admin/account/${a.id}${purge ? '?purge=1' : ''}`, { method: 'DELETE' });
    if (!r.ok) { flash('Failed'); return; }
    flash(purge ? 'Deleted' : 'Archived'); load();
  };

  const bulk = async (patch: any) => {
    if (!d) return;
    for (const a of d.accounts as AdmAccount[]) if (!a.override.archived) await patchAccount(a.id, patch);
    load();
  };

  if (!d) return (
    <div className="shell">
      <TopBar active="admin" at={0} err={err} isAdmin />
      <div className="empty">{err ? `Cannot load: ${err}` : 'Loading…'}</div>
    </div>
  );

  const on = (k: string) => settings[k] === '1';
  const live = (d.accounts as AdmAccount[]).filter(a => !a.override.archived);
  const archived = (d.accounts as AdmAccount[]).filter(a => a.override.archived);
  const publicCount = live.filter(a => a.override.visible).length;

  return (
    <div className="shell adm">
      <TopBar active="admin" at={Date.now()} err={err} isAdmin headline={settings.public_headline} />

      <div className="row between" style={{ flexWrap: 'wrap', gap: 12 }}>
        <div>
          <h2 style={{ margin: 0 }}>Admin</h2>
          <div className="sub">
            {publicCount} of {live.length} accounts are public · visitors need no password · you do
          </div>
        </div>
        <div className="row" style={{ gap: 10 }}>
          {saved ? <span className="saved">{saved}</span> : null}
          <Link href="/" className="btn" style={{ textDecoration: 'none' }}>View public site →</Link>
        </div>
      </div>

      {!on('public_enabled') ? (
        <Notice tone="warn">The public site is switched OFF. Visitors see an empty page. Only you can see the data.</Notice>
      ) : publicCount === 0 ? (
        <Notice>Nothing is public yet. Switch <b>Public</b> on for an account below to publish it.</Notice>
      ) : null}

      {/* ---------- public page settings ---------- */}
      <Glass title="Public page">
        <div className="grid two" style={{ gap: 18 }}>
          <div className="stack" style={{ gap: 14 }}>
            <Field label="Headline (replaces SAPSAN in the top bar)">
              <input type="text" value={settings.public_headline ?? ''} maxLength={60}
                onChange={e => setSettings({ ...settings, public_headline: e.target.value })}
                onBlur={e => saveSettings({ public_headline: e.target.value })} />
            </Field>
            <Field label="Subtitle">
              <input type="text" value={settings.public_sub ?? ''} maxLength={120}
                onChange={e => setSettings({ ...settings, public_sub: e.target.value })}
                onBlur={e => saveSettings({ public_sub: e.target.value })} />
            </Field>
            <Field label="Disclaimer (shown at the bottom of every public page)">
              <textarea value={settings.public_disclaimer ?? ''} maxLength={600}
                onChange={e => setSettings({ ...settings, public_disclaimer: e.target.value })}
                onBlur={e => saveSettings({ public_disclaimer: e.target.value })} />
            </Field>
          </div>
          <div className="stack" style={{ gap: 14 }}>
            <div className="label">What the public sees</div>
            <Switch on={on('public_enabled')} onChange={v => saveSettings({ public_enabled: v })}
              label="Public site is live" title="Off = visitors see an empty page" />
            <Switch on={on('public_show_portfolio_money')} onChange={v => saveSettings({ public_show_portfolio_money: v })}
              label="Portfolio totals in money"
              title="The combined USD total and the per-currency breakdown. Only accounts whose money is public are counted." />
            <Switch on={on('public_show_strategies')} onChange={v => saveSettings({ public_show_strategies: v })}
              label="Strategy breakdown" />
            <Switch on={on('public_show_alerts')} onChange={v => saveSettings({ public_show_alerts: v })}
              label="Alerts panel" title="Alert text can quote amounts, so only money-public accounts ever appear here" />
            <div className="sub faint" style={{ fontSize: 12, lineHeight: 1.6 }}>
              Portfolio totals only ever add up accounts whose money you published. If one account&apos;s money is
              hidden, it is left out of the total as well, so the total cannot be used to work it out.
            </div>
          </div>
        </div>
      </Glass>

      {/* ---------- accounts ---------- */}
      <Glass title="Accounts" right={
        <div className="row" style={{ gap: 8 }}>
          <button onClick={() => bulk({ visible: true })}>Publish all</button>
          <button onClick={() => bulk({ visible: false })}>Hide all</button>
        </div>
      }>
        {!live.length ? <div className="empty">No accounts reporting yet.</div> : null}
        {live.map(a => (
          <div className="accrow" key={a.id}>
            <div className="row between" style={{ flexWrap: 'wrap', gap: 10 }}>
              <div>
                <div className="row" style={{ gap: 9 }}>
                  <span className="live"><span className={`dot ${a.online ? '' : 'off'}`} /></span>
                  <b>{a.realLabel}</b>
                  <span className="chip">{a.currency}</span>
                  <span className="chip">{a.isReal ? 'real' : 'demo'}</span>
                  {a.hasProp ? <span className="chip">prop</span> : null}
                  {a.override.visible ? <span className="chip pos">public</span> : <span className="chip">private</span>}
                </div>
                <div className="meta" style={{ marginTop: 4 }}>
                  {a.company || a.server} · #{a.login} · {money(a.equity, a.currency)} · {a.closedTrades} trades ·
                  {' '}{a.online ? 'live' : `last seen ${ago(a.lastSeen)}`}
                </div>
              </div>
              <div className="row" style={{ gap: 8 }}>
                <a className="btn" style={{ textDecoration: 'none', fontSize: 13 }} href={`/api/export?account=${a.id}&range=all`}>CSV</a>
                <Link className="btn" style={{ textDecoration: 'none', fontSize: 13 }} href={`/accounts/${a.id}`}>Open</Link>
                <button onClick={() => removeAccount(a, false)}>Archive</button>
                <button className="danger" onClick={() => removeAccount(a, true)}>Delete</button>
              </div>
            </div>

            <div className="grid two" style={{ gap: 14 }}>
              <Field label="Public name (what visitors see instead of the real name)">
                <input type="text" placeholder={`Account ${live.indexOf(a) + 1}`} maxLength={60}
                  defaultValue={a.override.alias ?? ''}
                  onBlur={e => patchAccount(a.id, { alias: e.target.value })} />
              </Field>
              <div className="flags" style={{ alignItems: 'center' }}>
                <Switch on={a.override.visible} onChange={v => patchAccount(a.id, { visible: v })}
                  label="Public" title="Show this account on the public site at all" />
                <Switch on={a.override.showMoney} onChange={v => patchAccount(a.id, { showMoney: v })}
                  label="Money" title="Balance, equity and P&L amounts. Off = percentages, ratios and R only" />
                <Switch on={a.override.showHistory} onChange={v => patchAccount(a.id, { showHistory: v })}
                  label="History" title="The trade history table and CSV export" />
                <Switch on={a.override.showPositions} onChange={v => patchAccount(a.id, { showPositions: v })}
                  label="Positions" title="Open positions and pending orders" />
                <Switch on={a.override.showProp} onChange={v => patchAccount(a.id, { showProp: v })}
                  label="Prop rules" title="Daily loss, max drawdown and target bars" />
                <Switch on={a.override.showBroker} onChange={v => patchAccount(a.id, { showBroker: v })}
                  label="Broker &amp; login" title="Broker name, server and account number" />
              </div>
            </div>
          </div>
        ))}
      </Glass>

      {archived.length ? (
        <Glass title={`Archived (${archived.length})`}>
          {archived.map(a => (
            <div className="row between accrow" key={a.id} style={{ alignItems: 'center' }}>
              <div>
                <b>{a.realLabel}</b>
                <div className="meta">{a.company || a.server} · #{a.login} · {a.closedTrades} trades · still receiving data</div>
              </div>
              <div className="row" style={{ gap: 8 }}>
                <button onClick={() => patchAccount(a.id, { archived: false })}>Restore</button>
                <button className="danger" onClick={() => removeAccount(a, true)}>Delete permanently</button>
              </div>
            </div>
          ))}
        </Glass>
      ) : null}

      {/* ---------- strategies ---------- */}
      <Glass title="Strategies" right={<span className="chip">{d.strategies.length} seen in the data</span>}>
        {!d.strategies.length ? <div className="empty">No strategy tags yet.</div> : (
          <div className="scroll"><table>
            <thead><tr><th>Tag</th><th>Built-in name</th><th>Your name</th><th className="r">Public</th></tr></thead>
            <tbody>{d.strategies.map((s: any) => (
              <tr key={s.tag}>
                <td><code className="faint">{s.tag}</code></td>
                <td className="sub">{s.builtIn}</td>
                <td>
                  <input type="text" placeholder={s.builtIn} maxLength={60} defaultValue={s.name ?? ''}
                    onBlur={e => patchStrategy(s.tag, { name: e.target.value })} />
                </td>
                <td className="r">
                  <Switch on={s.visible} onChange={v => patchStrategy(s.tag, { visible: v })} label="" />
                </td>
              </tr>
            ))}</tbody>
          </table></div>
        )}
        <p className="sub" style={{ marginTop: 12 }}>
          Leave &ldquo;Your name&rdquo; empty to keep the built-in name. Hiding a strategy removes it from the public
          strategy tables; its trades still count towards account totals.
        </p>
      </Glass>

      <Glass title="Export">
        <div className="row" style={{ gap: 10, flexWrap: 'wrap' }}>
          {['today', 'week', 'month', 'quarter', 'year', 'all'].map(r => (
            <a key={r} className="btn" style={{ textDecoration: 'none' }} href={`/api/export?account=all&range=${r}`}>
              Portfolio · {r}
            </a>
          ))}
        </div>
        <p className="sub" style={{ marginTop: 12 }}>
          CSV of every closed trade across all accounts whose history is published, in each account&apos;s own currency.
        </p>
      </Glass>

      <Glass title="Connection">
        <p className="sub" style={{ lineHeight: 1.7 }}>
          The EA pushes to <code>/api/ingest</code> with its own bearer key and is not affected by anything on this page.
          Changing visibility only changes what visitors see; data keeps arriving either way.
          To rotate the key or the admin password, change <code>INGEST_KEY</code> or <code>DASHBOARD_PASSWORD</code> in
          the Vercel project settings and redeploy &mdash; then update the EA input to match.
        </p>
      </Glass>
    </div>
  );
}
