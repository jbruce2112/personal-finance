import { useState } from 'react';
import { amount, Change, MEASURES, Meter, NetWorthChart, Ranges, SplitBar, type Measure } from '../charts';
import { Amount } from '../inputs';
import { api, day, GROUPS, isDebt, KINDS, money, pct, toCents, todayIso, useApi } from '../lib';
import { periodName, WhyList } from './Changes';
import { Card, Dialog, Field, Form, KindSelect, LoadError, Notice } from '../ui';

export function Overview() {
  const [range, setRange] = useState('1y'), { data: o, error, reload } = useApi(`/overview?range=${range}`, true), [adding, setAdding] = useState(false), [measure, setMeasure] = useState<Measure>('net');
  if (error && !o) return <LoadError error={error} retry={reload} />;
  if (!o) return null;
  const open = o.accounts.filter((a: any) => !a.closed), due = open.filter((a: any) => a.due).length, add = adding && <AddAccount onClose={() => setAdding(false)} onDone={() => { setAdding(false); reload(); }} />;
  const closed = o.accounts.filter((a: any) => a.closed && a.inRange);
  const pick = (m: Measure) => <button className="pick" aria-pressed={measure === m} title={`Show ${MEASURES[m].toLowerCase()} in the chart`} onClick={() => setMeasure(m)}><span className="muted">{MEASURES[m]}</span><b>{money(amount(o, m))}</b></button>;
  const stale = error && <LoadError error={error} retry={reload} />;
  if (!o.accounts.length) return (
    <>{stale}<Card className="empty">
      <h1>See your net worth</h1><p className="muted">Import a file from your bank or brokerage, or add an account and type its balance.</p>
      <div className="row"><a className="button primary" href="#/import">Import a file</a><button onClick={() => setAdding(true)}>Add an account</button></div>{add}
    </Card></>
  );
  return (
    <>
      {stale}
      {o.backupFailed && <Notice tone="warn">The last automatic backup didn’t work. <a href="#/settings">See backups</a></Notice>}
      {due > 0 && <div className="nudge card"><span><b>Time to update balances</b><small className="muted">{due === 1 ? '1 account needs' : `${due} accounts need`} an update.</small></span><a className="button primary" href="#/checkin">Update balances</a></div>}
      <Card>
        <div className="hero">
          <div><h1>{pick('net')}</h1><Change name={measure === 'net' ? undefined : MEASURES[measure]} owed={measure === 'debts'} change={o.change[measure]} /></div><div className="stats">{pick('assets')}{pick('debts')}</div>
        </div>
        <Ranges value={range} onChange={setRange} />
        <NetWorthChart points={o.series} measure={measure} since={measure === 'net' ? o.series[0]?.date ?? null : o.since[measure]} />
      </Card>
      {o.why && <Card title={`Why ${measure === 'net' ? 'it' : 'net worth'} changed in ${periodName(o.why)}`} action={<a className="nowrap" href="#/changes">See every month</a>}><WhyList period={o.why} /></Card>}
      <div className="cols">
        <Card title="What you own"><SplitBar parts={GROUPS.filter((g) => g.id !== 'debt').map((g) => ({ label: g.label, color: g.color, cents: o.byGroup[g.id] }))} /></Card>
        <Card title="Goal" action={<a href="#/retirement">{o.goals.length ? 'See retirement' : 'Set a goal'}</a>}>
          {o.goals.map((g: any) => <div key={g.id} className="goal"><p className="goal-head"><b>{g.name}</b><b>{pct(g.current / g.cents)}</b></p><Meter value={g.current / g.cents} label={`Progress to ${g.name}`} />
            <p className="muted small">{money(g.current)} of {money(g.cents)} in {g.basis === 'net' ? 'net worth' : 'investments'}. {g.current >= g.cents ? 'You’ve reached it.' : `${money(g.cents - g.current)} to go.`}</p></div>)}
          {!o.goals.length && <p className="muted">Fill in the Retirement page to see how close you are to retiring.</p>}
        </Card>
      </div>
      <section className="accounts">
        <header><h2>Accounts</h2><div className="row"><a className="button" href="#/checkin">Update balances</a><a className="button" href="#/import">Import</a><button onClick={() => setAdding(true)}>Add account</button></div></header>
        {GROUPS.map((g) => {
          const list = open.filter((a: any) => a.group === g.id).sort((a: any, b: any) => Math.abs(b.cents ?? 0) - Math.abs(a.cents ?? 0));
          return list.length > 0 && <Card key={g.id} className="group"><h3><i style={{ background: g.color }} />{g.label}<span>{money(isDebt(list[0].kind) ? -o.byGroup.debt : o.byGroup[g.id])}</span></h3>
            <ul className="list">{list.map((a: any) => <li key={a.id}><a href={`#/account/${a.id}`}><span><b>{a.name}</b><small className="muted">{KINDS[a.kind]} · {a.asOf ? `as of ${day(a.asOf)}` : 'no balance yet, so it isn’t counted'}{a.asOf && a.due && <em className="stale"> · needs an update</em>}</small></span><span>{money(a.cents === null ? null : isDebt(a.kind) ? -a.cents : a.cents)}</span></a></li>)}</ul></Card>;
        })}
        {closed.length > 0 && <Card><details><summary>Closed accounts</summary><ul className="list">{closed.map((a: any) => <li key={a.id}><a href={`#/account/${a.id}`}><span>{a.name}</span><span>{money(a.cents === null ? null : isDebt(a.kind) ? 0 - a.cents : a.cents)}</span></a></li>)}</ul></details></Card>}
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
        <div className="two"><Field label={isDebt(f.kind) ? 'Amount you owe' : 'Value'}><Amount inputMode="decimal" value={f.bal} onChange={(e) => up({ bal: e.target.value })} /></Field>
          <Field label="As of"><input type="date" max={todayIso()} value={f.date} onChange={(e) => up({ date: e.target.value })} /></Field></div>
      </Form>
    </Dialog>
  );
}
