import { useRef, useState, type KeyboardEvent } from 'react';
import { api, day, GROUPS, isDebt, KINDS, money, signed, toCents, useApi, useKept } from '../lib';
import { Amount } from '../inputs';
import { Card, Form, LoadError, Notice } from '../ui';
import { EditHoldings } from './Account';

/** Every account on one page, so a month's balances can be typed in one go. */
export function CheckinPage() {
  const { data, error, reload } = useApi('/checkin'), [typed, setTyped] = useKept<Record<number, string>>('checkin', {}), [same, setSame] = useKept<Record<number, boolean>>('checkin-same', {});
  const back = useRef(Object.keys(typed).length > 0);
  const [editing, setEditing] = useState<any>(null), [failed, setFailed] = useState(''), [done, setDone] = useState<{ saved: number; before: number; net: number } | null>(null);
  if (error && !data) return <LoadError error={error} retry={reload} />;
  if (!data) return null;
  const due = data.accounts.filter((a: any) => a.due), rest = data.accounts.filter((a: any) => !a.due);
  const filled = data.accounts.filter((a: any) => (a.hasPositions ? same[a.id] : typed[a.id]?.trim()));
  const change = filled.reduce((s: number, a: any) => { const c = a.hasPositions ? null : toCents(typed[a.id]); return c === null ? s : s + (isDebt(a.kind) ? -c : c) - (a.cents ?? 0); }, 0);
  const edit = (id: number) => { setFailed(''); api(`/accounts/${id}`).then(setEditing, (e) => setFailed(e.message)); };
  // Enter goes on to the next box. Saving half a list by accident would be easy otherwise.
  const next = (e: KeyboardEvent<HTMLInputElement>) => {
    if (e.key !== 'Enter') return;
    const boxes = [...e.currentTarget.form!.querySelectorAll<HTMLInputElement>('.checkin input')].filter((x) => x.offsetParent), to = boxes[boxes.indexOf(e.currentTarget) + 1];
    if (to) { e.preventDefault(); to.focus(); }
  };
  const row = (a: any) => <Row key={a.id} a={a} text={typed[a.id] ?? ''} same={!!same[a.id]} onText={(t: string) => { setDone(null); const { [a.id as number]: _, ...others } = typed; setTyped(t.trim() ? { ...others, [a.id]: t } : others); }} onSame={(on: boolean) => { setDone(null); const { [a.id as number]: _, ...others } = same; setSame(on ? { ...others, [a.id]: true } : others); }} onEdit={() => edit(a.id)} onKey={next} />;
  const groups = (list: any[]) => GROUPS.map((g) => {
    const l = list.filter((a) => a.group === g.id).sort((a, b) => Math.abs(b.cents ?? 0) - Math.abs(a.cents ?? 0));
    return l.length > 0 && <section key={g.id} className="group"><h3><i style={{ background: g.color }} />{g.label}</h3><ul className="checkin">{l.map(row)}</ul></section>;
  });
  return (
    <>
      <p><a href="#/">← Overview</a></p>
      <h1 className="page">Update balances</h1>
      {done && <Notice tone="good">Saved {done.saved} account{done.saved === 1 ? '' : 's'}. Your net worth is {money(done.net)}{done.net !== done.before && `, ${done.net > done.before ? 'up' : 'down'} ${money(Math.abs(done.net - done.before))}`}. <a href="#/">See the overview</a></Notice>}
      {error && <LoadError error={error} retry={reload} />}
      {failed && <Notice tone="bad">{failed}</Notice>}
      {!data.accounts.length ? <Card><p>There are no accounts to update yet. <a href="#/">Add one on the overview</a>.</p></Card> :
        <Form submit={filled.length ? `Save ${filled.length} account${filled.length === 1 ? '' : 's'}` : 'Save'} className="commit" note={filled.length ? <>Changes your net worth by <b>{signed(change)}</b></> : 'Leave out any you don’t have yet.'} disabled={!filled.length} onSubmit={async () => {
          const balances = filled.filter((a: any) => !a.hasPositions).map((a: any) => {
            const c = toCents(typed[a.id]);
            if (c === null) throw new Error(`Enter the balance of ${a.name} as a number.`);
            return { id: a.id, cents: isDebt(a.kind) ? -c : c };
          });
          const ids: number[] = filled.filter((a: any) => a.hasPositions).map((a: any) => a.id), sent = { ...typed };
          setDone(await api('/checkin', 'POST', { balances, same: ids }));
          // What was typed or ticked while that was on its way isn't saved yet, so it stays.
          setTyped((now) => Object.fromEntries(Object.entries(now).filter(([id, t]) => !balances.some((b: any) => b.id === +id) || t !== sent[+id])));
          setSame((now) => Object.fromEntries(Object.entries(now).filter(([id]) => !ids.includes(+id))));
          reload(); scrollTo(0, 0);
        }}>
          {due.length > 0 ? <Card title="Needs an update"><p className="muted">Enter what each account holds today. For debts, enter what you owe.</p>{groups(due)}</Card>
            : !done && <Notice tone="good">Everything is up to date. You can still change a balance below.</Notice>}
          {rest.length > 0 && <Card><details className="flat" open={!due.length || back.current || undefined}><summary>Up to date ({rest.length})</summary>{groups(rest)}</details></Card>}
        </Form>}
      {editing && <EditHoldings a={editing} onClose={() => setEditing(null)} onDone={() => { const { [editing.id as number]: _, ...others } = same; setSame(others); setEditing(null); reload(); }} />}
    </>
  );
}

function Row({ a, text, same, onText, onSame, onEdit, onKey }: any) {
  const debt = isDebt(a.kind), shown = a.cents === null ? null : debt ? -a.cents : a.cents, c = toCents(text), diff = c === null || shown === null ? null : c - shown;
  // More debt is bad news, more of anything else is good.
  const tone = !diff ? 'muted' : diff > 0 === debt ? 'down' : 'up';
  return (
    <li>
      <div><b>{a.name}</b><small className="muted">{KINDS[a.kind]} · {a.asOf ? `${a.hasPositions ? 'holdings from' : 'as of'} ${day(a.asOf)}` : 'no balance yet'}</small>
        {a.oldPrice && <small>Uses a price from {day(a.oldPrice)}. <a href="#/holdings">Update prices</a></small>}</div>
      <span className="was"><small className="muted">{a.hasPositions ? 'Worth' : debt ? 'Owed' : 'Was'}</small>{money(shown, true)}</span>
      {a.hasPositions ? <div className="now">{a.due ? <label className="check"><input type="checkbox" checked={same} onChange={(e) => onSame(e.target.checked)} aria-label={`Same holdings in ${a.name}`} /> Same holdings</label> : <span />}<button type="button" className="link" onClick={onEdit} aria-label={`Edit holdings in ${a.name}`}>Edit holdings</button></div>
        : <div className="now"><Amount inputMode="decimal" autoComplete="off" aria-label={`${debt ? 'Owed on' : 'Balance of'} ${a.name}`} aria-invalid={(!!text.trim() && c === null) || undefined} placeholder={debt ? 'Owed now' : 'Balance now'} value={text} onChange={(e) => onText(e.target.value)} onKeyDown={onKey} />
          {text.trim() ? <small className={c === null ? 'bad-text' : tone}>{c === null ? 'Not a number' : diff === null ? '' : diff ? signed(diff) : 'No change'}</small>
            : a.due && shown !== null && <button type="button" className="link" onClick={() => onText((shown / 100).toFixed(2))} aria-label={`No change in ${a.name}`}>No change</button>}</div>}
    </li>
  );
}
