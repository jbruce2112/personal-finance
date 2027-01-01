import { useState } from 'react';
import { Meter, NetWorthChart, SplitBar } from '../charts';
import { api, day, GROUPS, isDebt, KINDS, money, pct, signed, toCents, todayIso, useApi } from '../lib';
import { periodName, WhyList } from './Changes';
import { Card, Dialog, Field, Form, KindSelect, LoadError, Notice } from '../ui';

const RANGES = [['1m', '1M'], ['6m', '6M'], ['ytd', 'YTD'], ['1y', '1Y'], ['5y', '5Y'], ['all', 'All']];

export function Overview() {
  const [range, setRange] = useState('all'), { data: o, error, reload } = useApi(`/overview?range=${range}`), [adding, setAdding] = useState(false);
  if (error) return <LoadError error={error} retry={reload} />;
  if (!o) return null;
  const open = o.accounts.filter((a: any) => !a.closed), due = open.filter((a: any) => a.due).length, add = adding && <AddAccount onClose={() => setAdding(false)} onDone={() => { setAdding(false); reload(); }} />;
  if (!o.accounts.length) return (
    <Card className="empty">
      <h1>See your net worth</h1><p className="muted">Import a file from your bank or brokerage, or add an account and type its balance.</p>
      <div className="row"><a className="button primary" href="#/import">Import a file</a><button onClick={() => setAdding(true)}>Add an account</button></div>{add}
    </Card>
  );
  return (
    <>
      {o.backupFailed && <Notice tone="warn">The last automatic backup didn’t work. <a href="#/settings">See backups</a></Notice>}
      {due > 0 && <div className="nudge card"><span><b>Time to update balances</b><small className="muted">{due === 1 ? '1 account needs' : `${due} accounts need`} an update.</small></span><a className="button primary" href="#/checkin">Update balances</a></div>}
      <Card>
        <div className="hero">
          <div><span className="muted">Net worth</span><h1>{money(o.net)}</h1></div>
          <dl className="stats"><div><dt>Assets</dt><dd>{money(o.assets)}</dd></div><div><dt>Debts</dt><dd>{money(-o.debts)}</dd></div></dl>
        </div>
        <ul className="changes">{o.changes.map((c: any) => (
          <li key={c.label}><span className="muted">{c.label}</span> <b className={c.cents < 0 ? 'down' : 'up'}><span aria-hidden="true">{c.cents < 0 ? '▼' : '▲'}</span> {signed(c.cents)}{c.pct !== null && ` (${pct(c.pct)})`}</b>
            {c.newAccounts > 0 && <small className="muted"> includes {c.newAccounts} account{c.newAccounts > 1 ? 's' : ''} with no balance before then</small>}</li>))}</ul>
        <div className="seg" role="group" aria-label="Time range">{RANGES.map(([v, l]) => <button key={v} aria-pressed={range === v} onClick={() => setRange(v)}>{l}</button>)}</div>
        <NetWorthChart points={o.series} />
      </Card>
      {o.why && <Card title={`Why it changed in ${periodName(o.why)}`} action={<a className="nowrap" href="#/changes">See every month</a>}><WhyList period={o.why} /></Card>}
      <div className="cols">
        <Card title="What you own"><SplitBar parts={GROUPS.filter((g) => g.id !== 'debt').map((g) => ({ label: g.label, color: g.color, cents: o.byGroup[g.id] }))} /></Card>
        <Card title="Goal" action={<a href="#/retirement">{o.goals.length ? 'See retirement' : 'Set a goal'}</a>}>
          {o.goals.map((g: any) => <div key={g.id} className="goal"><p className="goal-head"><b>{g.name}</b><b>{pct(g.current / g.cents)}</b></p><Meter value={g.current / g.cents} label={`Progress to ${g.name}`} />
            <p className="muted small">{money(g.current)} of {money(g.cents)} in {g.basis === 'net' ? 'net worth' : 'investments'}. {g.current >= g.cents ? 'You’ve reached it.' : `${money(g.cents - g.current)} to go.`}</p></div>)}
          {!o.goals.length && <p className="muted">Fill in the Retirement page to see how close you are to retiring.</p>}
        </Card>
      </div>
      <section className="accounts">
        <header><h2>Accounts</h2><div className="row"><a className="button" href="#/checkin">Update balances</a><button onClick={() => setAdding(true)}>Add account</button></div></header>
        {GROUPS.map((g) => {
          const list = open.filter((a: any) => a.group === g.id).sort((a: any, b: any) => Math.abs(b.cents ?? 0) - Math.abs(a.cents ?? 0));
          return list.length > 0 && <Card key={g.id} className="group"><h3><i style={{ background: g.color }} />{g.label}<span>{money(isDebt(list[0].kind) ? -o.byGroup.debt : o.byGroup[g.id])}</span></h3>
            <ul className="list">{list.map((a: any) => <li key={a.id}><a href={`#/account/${a.id}`}><span><b>{a.name}</b><small className="muted">{KINDS[a.kind]} · {a.asOf ? `as of ${day(a.asOf)}` : 'no balance yet, so it isn’t counted'}{a.asOf && a.due && <em className="stale"> · needs an update</em>}</small></span><span>{money(a.cents === null ? null : isDebt(a.kind) ? -a.cents : a.cents)}</span></a></li>)}</ul></Card>;
        })}
        {o.accounts.some((a: any) => a.closed) && <Card><details><summary>Closed accounts</summary><ul className="list">{o.accounts.filter((a: any) => a.closed).map((a: any) => <li key={a.id}><a href={`#/account/${a.id}`}><span>{a.name}</span><span>{money(a.cents)}</span></a></li>)}</ul></details></Card>}
      </section>
      {add}
    </>
  );
}

function AddAccount({ onClose, onDone }: { onClose: () => void; onDone: () => void }) {
  const [f, set] = useState({ name: '', kind: 'checking', bal: '', date: todayIso() }), up = (p: object) => set({ ...f, ...p });
  return (
    <Dialog title="Add an account" onClose={onClose}>
      <Form submit="Add account" onSubmit={async () => {
        const c = f.bal.trim() ? toCents(f.bal) : undefined;
        if (c === null) throw new Error('Enter the balance as a number.');
        await api('/accounts', 'POST', { name: f.name, kind: f.kind, ...(c === undefined ? {} : { cents: isDebt(f.kind) ? -c : c, date: f.date }) });
        onDone();
      }}>
        <Field label="Name"><input required maxLength={100} autoFocus value={f.name} onChange={(e) => up({ name: e.target.value })} /></Field>
        <Field label="Type"><KindSelect value={f.kind} onChange={(kind) => up({ kind })} /></Field>
        <div className="two"><Field label={isDebt(f.kind) ? 'Amount you owe' : 'Value'}><input inputMode="decimal" value={f.bal} onChange={(e) => up({ bal: e.target.value })} /></Field>
          <Field label="As of"><input type="date" max={todayIso()} value={f.date} onChange={(e) => up({ date: e.target.value })} /></Field></div>
      </Form>
    </Dialog>
  );
}
