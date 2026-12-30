import { useEffect, useRef, useState, type ClipboardEvent, type KeyboardEvent, type PointerEvent } from 'react';
import { Meter } from '../charts';
import { api, day, money, toCents, useApi } from '../lib';
import { Card, Confirm, Dialog, Field, Form, LoadError } from '../ui';

interface Line { name: string; cost: string; done: boolean }
const dollars = (c: number | null | undefined) => (c == null ? '' : (c / 100).toFixed(2).replace(/\.00$/, ''));
const EMPTY: Line = { name: '', cost: '', done: false };

/** Rows copied from a spreadsheet: a name, then the first amount after it. A checkbox column says what's done, and totals and headings are left out. */
export function pastedLines(text: string): Line[] {
  return text.split(/\r?\n/).flatMap((row) => {
    const cells = row.split('\t').map((c) => c.trim()), box = /^(true|false)$/i.test(cells[0]) ? cells.shift()! : '';
    const at = cells.findIndex((c) => c && toCents(c) === null), cost = at < 0 ? undefined : cells.slice(at + 1).find((c) => toCents(c) !== null);
    return cost === undefined || /^(sub)?total\b/i.test(cells[at]) ? [] : [{ name: cells[at], cost: dollars(toCents(cost)), done: /^true$/i.test(box) }];
  });
}

export function ProjectsPage() {
  const { data, error, reload } = useApi('/projects'), [open, setOpen] = useState<{ project?: any } | null>(null);
  if (error) return <LoadError error={error} retry={reload} />;
  if (!data) return null;
  // Broken-down projects first, and finished ones last.
  const rank = (p: any) => (p.done ? 2 : p.items.length ? 0 : 1), sorted = [...data.projects].sort((a, b) => rank(a) - rank(b));
  const add = <button className="primary" onClick={() => setOpen({})}>Add project</button>;
  return (
    <>
      {data.projects.length ? <Card title="Projects" action={add}><p className="muted">What each project costs, line by line. To plan for one, choose it as an event or savings target in the <a href="#/cash">cash plan</a>, or as a one-time amount in a <a href="#/plan">plan</a>. They use the total from here.</p></Card>
        : <Card className="empty"><h1>Break a project into its costs</h1><p className="muted">List what goes into a project, such as a new deck. Its total can then be a savings target or a cost in your plans.</p><div className="row">{add}</div></Card>}
      {sorted.map((p: any) => <Project key={p.id} p={p} edit={() => setOpen({ project: p })} />)}
      {open && <ProjectDialog project={open.project} close={() => setOpen(null)} saved={() => { setOpen(null); reload(); }} />}
    </>
  );
}

function Project({ p, edit }: { p: any; edit: () => void }) {
  const count = p.items.filter((i: any) => i.done).length, paid = p.items.reduce((s: number, i: any) => s + (i.done ? i.cents : 0), 0);
  const uses = [p.date && `In the cash plan on ${day(p.date)}`, p.savingIn.length > 0 && `Savings target in the cash plan for ${p.savingIn.join(' and ')}`, ...p.plans.map((x: any) => `In the plan “${x.name}” for ${x.year}`)].filter(Boolean);
  return (
    <Card title={p.name} action={<button aria-label={`Edit ${p.name}`} onClick={edit}>Edit</button>}>
      <p className="big">{money(p.cents)}{p.done && <span className="tag done">✓ Done</span>}</p>
      {p.items.length > 0 && <>
        {count > 0 && !p.done && <><Meter value={p.cents > 0 ? paid / p.cents : 0} label={`Done so far on ${p.name}`} /><p className="small muted">{count} of {p.items.length} done. {money(p.cents - paid)} still to go.</p></>}
        <div className="scroll"><table><thead><tr><th>What</th><th className="n">Cost</th></tr></thead><tbody>{p.items.map((i: any, k: number) => <tr key={k}><td>{i.done && !p.done && <span className="up">✓ <span className="sr">Done: </span></span>}{i.name}</td><td className="n">{money(i.cents)}</td></tr>)}</tbody></table></div></>}
      {uses.length > 0 ? <ul className="uses small muted">{uses.map((u) => <li key={u}>{u}</li>)}</ul> : !p.done && <p className="small muted">Not in a plan yet.</p>}
    </Card>
  );
}

export function ProjectDialog({ project: p, close, saved }: { project?: any; close: () => void; saved: () => void }) {
  const [name, setName] = useState(p?.name ?? ''), [cost, setCost] = useState(dollars(p?.cents)), [done, setDone] = useState(!!p?.done);
  const [lines, setLines] = useState<Line[]>(() => (p?.items ?? []).map((i: any) => ({ name: i.name, cost: dollars(i.cents), done: i.done })));
  const ch = (i: number, x: Partial<Line>) => setLines(lines.map((l, k) => (k === i ? { ...l, ...x } : l)));
  const blank = (l: Line) => !l.name.trim() && !l.cost.trim(), total = lines.reduce((s, l) => s + (toCents(l.cost) ?? 0), 0);
  const paste = (i: number) => (e: ClipboardEvent) => {
    const text = e.clipboardData.getData('text/plain'), rows = /[\t\n]/.test(text) ? pastedLines(text) : [];
    if (!rows.length) return;
    e.preventDefault();
    setLines([...lines.slice(0, i), ...(blank(lines[i]) ? [] : [lines[i]]), ...rows, ...lines.slice(i + 1)]);
  };
  // The line being dragged. Rows keep their place in the page and only their contents move, so the handle that was grabbed stays under the pointer's control.
  const body = useRef<HTMLTableSectionElement>(null), held = useRef<number | null>(null), y = useRef(0), [dragged, setDragged] = useState<number | null>(null);
  const move = (from: number, to: number) => setLines((ls) => { const out = [...ls]; out.splice(to, 0, ...out.splice(from, 1)); return out; });
  const focusHandle = (i: number) => body.current!.rows[i].querySelector<HTMLElement>('.grip')!.focus();
  const grab = (i: number) => (e: PointerEvent) => { if (e.button) return; e.currentTarget.setPointerCapture(e.pointerId); held.current = i; y.current = e.clientY; setDragged(i); };
  const place = () => {
    const from = held.current;
    if (from === null) return;
    const rows = [...body.current!.rows], at = rows.findIndex((row) => y.current < row.getBoundingClientRect().bottom), to = at < 0 ? rows.length - 1 : at;
    if (to !== from) { move(from, to); held.current = to; setDragged(to); }
  };
  const drag = (e: PointerEvent) => { y.current = e.clientY; place(); };
  // Held near the top or bottom, the dialog scrolls, to reach lines that are out of view.
  const holding = dragged !== null;
  useEffect(() => {
    if (!holding) return;
    const box = body.current!.closest('dialog')!, timer = setInterval(() => {
      const { top, bottom } = box.getBoundingClientRect(), was = box.scrollTop;
      box.scrollTop += y.current < top + 50 ? -10 : y.current > bottom - 50 ? 10 : 0;
      if (box.scrollTop !== was) place();
    }, 20);
    return () => clearInterval(timer);
  }, [holding]);
  const drop = () => { if (held.current === null) return; focusHandle(held.current); held.current = null; setDragged(null); };
  const arrow = (i: number) => (e: KeyboardEvent) => {
    const to = i + ({ ArrowUp: -1, ArrowDown: 1 }[e.key] ?? 0);
    if (to === i) return;
    e.preventDefault();
    if (held.current === null && to >= 0 && to < lines.length) { move(i, to); focusHandle(to); }
  };
  const save = async () => {
    const items = lines.filter((l) => !blank(l)).map((l) => {
      const cents = toCents(l.cost);
      if (!l.name.trim()) throw new Error('Give every line a name.');
      if (cents === null) throw new Error(`Enter what “${l.name.trim()}” costs in dollars.`);
      return { name: l.name, cents, done: l.done };
    });
    const single = toCents(cost);
    if (!items.length && (single === null || single < 0)) throw new Error('Enter the cost in dollars, or break it down.');
    await api(p ? `/cash/projects/${p.id}` : '/cash/projects', p ? 'PUT' : 'POST', { name, cents: items.length ? 0 : single, done, items });
    saved();
  };
  return (
    <Dialog title={p ? `Edit ${p.name}` : 'Add project'} onClose={close}>
      <Form submit="Save project" onSubmit={save} danger={p && <Confirm label="Delete" sure={p.eventId ? 'Delete, and its event' : 'Really delete'} onConfirm={async () => { await api(`/cash/projects/${p.id}`, 'DELETE'); saved(); }} />}>
        <Field label="Project"><input autoFocus required maxLength={200} value={name} onChange={(e) => setName(e.target.value)} /></Field>
        {lines.length > 0 ? <>
          <table className="edit lines"><thead><tr><th>What</th><th>Cost</th><th>Done</th><th /><th /></tr></thead><tbody ref={body}>{lines.map((l, i) => (
            <tr key={i} className={dragged === i ? 'dragged' : ''}><td><input aria-label={`Line ${i + 1}`} maxLength={200} value={l.name} onPaste={paste(i)} onChange={(e) => ch(i, { name: e.target.value })} /></td><td><input aria-label={`Cost of ${l.name || `line ${i + 1}`}`} inputMode="decimal" value={l.cost} onChange={(e) => ch(i, { cost: e.target.value })} /></td>
              <td><input type="checkbox" aria-label={`${l.name || `Line ${i + 1}`} is done`} checked={l.done} onChange={(e) => ch(i, { done: e.target.checked })} /></td>
              <td><button type="button" className="icon grip" title="Drag to reorder" aria-label={`Move ${l.name || 'line'}, ${i + 1} of ${lines.length}. Use the up and down arrow keys.`} disabled={lines.length < 2} onPointerDown={grab(i)} onPointerMove={drag} onLostPointerCapture={drop} onKeyDown={arrow(i)}>≡</button></td><td><button type="button" className="icon" aria-label={`Remove ${l.name || `line ${i + 1}`}`} onClick={() => setLines(lines.filter((_, k) => k !== i))}>✕</button></td></tr>))}</tbody></table>
          <div className="row"><button type="button" onClick={() => setLines([...lines, EMPTY])}>Add a line</button><span className="total">Total <b>{money(total)}</b></span></div>
          <p className="muted small">To bring in rows from a spreadsheet, copy them there and paste into an empty line. For a discount, start the cost with a minus. To change the order, drag a line by its ≡ handle.</p>
        </> : <><Field label="Cost"><input inputMode="decimal" value={cost} onChange={(e) => setCost(e.target.value)} /></Field><button type="button" onClick={() => setLines([EMPTY])}>Break it down</button></>}
        <label className="check whole"><input type="checkbox" checked={done} onChange={(e) => setDone(e.target.checked)} />The whole project is done</label>
      </Form>
    </Dialog>
  );
}
