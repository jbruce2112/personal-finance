import { useEffect, useRef, useState, type KeyboardEvent, type MouseEvent } from 'react';
import { CashChart, YearsChart } from '../charts';
import { dropDate } from '../drop';
import { api, day, money, pct, price, qty, signed, toCents, todayIso, useApi } from '../lib';
import { Card, Confirm, Dialog, Field, Form, LoadError, Menu, Notice } from '../ui';
import { ProjectDialog } from './Projects';

const short = (iso: string) => new Date(iso + 'T12:00').toLocaleDateString('en-US', { month: 'short', day: 'numeric' });
const dollars = (c: number | null | undefined) => (c == null ? '' : (c / 100).toFixed(2).replace(/\.00$/, ''));
const amount = (s: string, what = 'an amount') => { const c = toCents(s); if (c === null) throw new Error(`Enter ${what} in dollars.`); return c; };
const share = (s: string, what: string) => { const n = Number(s.replace(/[%\s]/g, '')); if (!s.trim() || !(n >= 0 && n <= 100)) throw new Error(`Enter ${what} as a percentage, from 0 to 100.`); return Math.round(n * 1e6) / 1e8; };
const percent = (x: number) => String(Math.round(x * 1e8) / 1e6);
type Open = { is: 'real' } | { is: 'event'; event?: any; fill?: any } | { is: 'loan' } | { is: 'project'; project?: any } | { is: 'settings' } | { is: 'price'; symbol: string } | null;

export function CashPage() {
  const [drop, setDrop] = useState(0), { data, error, reload } = useApi('/cash', true), what = useApi(drop ? `/cash?drop=${drop}` : null);
  // An answer counts only under the choice it was worked out for. When one can't be had, the buttons go back to the last that could.
  const mine = drop > 0 && what.of === `/cash?drop=${drop}` ? what.data : null, good = useRef(0), [whatError, setWhatError] = useState<string | null>(null);
  useEffect(() => { if (!drop || mine) good.current = drop; if (mine && !what.error) setWhatError(null); }, [drop, mine, what.error]);
  useEffect(() => { if (what.error) { setWhatError(what.error); if (!mine) setDrop(good.current); } }, [what.error]);
  const choose = (d: number) => { setWhatError(null); setDrop(d); };
  const [msg, setMsg] = useState<{ tone: 'good' | 'bad'; text: string } | null>(null), [file, setFile] = useState<any>(null);
  if (error && !data) return <LoadError error={error} retry={reload} />;
  if (!data) return null;
  const refresh = () => { reload(); what.reload(); };
  const put = async (cashPlan: any, replace: boolean) => { const r = await api('/cash/import', 'POST', { cashPlan, replace }); setFile(null); refresh(); setMsg({ tone: 'good', text: `Cash plan loaded, with ${r.events} events.` }); };
  const load = async (f: File) => {
    try {
      let b;
      try { b = JSON.parse(await f.text()); } catch { /* said below */ }
      if (!b?.cashPlan) throw new Error('That isn’t a cash plan file. Balances go on the Import page.');
      if (data.settings.start) setFile(b.cashPlan); else await put(b.cashPlan, false);
    } catch (e) { setMsg({ tone: 'bad', text: (e as Error).message }); }
  };
  const started = data.settings.start;
  return (
    <>
      {error && <LoadError error={error} retry={reload} />}
      {msg && <Notice tone={msg.tone}>{msg.text}</Notice>}
      {started ? <Plan data={data} what={mine} whatError={whatError} drop={drop} setDrop={choose} reload={refresh} load={load} /> : <Start load={load} done={refresh} />}
      {file && <Dialog title="Replace your cash plan?" onClose={() => setFile(null)}><Form submit="Replace it" onSubmit={() => put(file, true)}><p>The file’s {file.events?.length ?? 0} events, loan, projects and real balances take the place of everything on this page. To keep what you have now, save it to a file first.</p></Form></Dialog>}
    </>
  );
}

function FileButton({ onFile }: { onFile: (f: File) => void }) {
  const ref = useRef<HTMLInputElement>(null);
  return <><button type="button" onClick={() => ref.current?.click()}>Load a cash plan file</button><input ref={ref} type="file" hidden accept=".json,application/json" onChange={(e) => { const f = e.target.files?.[0]; if (f) onFile(f); e.target.value = ''; }} /></>;
}

function Start({ load, done }: { load: (f: File) => void; done: () => void }) {
  const [date, setDate] = useState(`${todayIso().slice(0, 4)}-01-01`), [cents, setCents] = useState('');
  return (
    <Card title="Plan the year’s cash">
      <p className="muted">List what comes in and goes out by date. You’ll see the balance after each event, and the lowest point of the year.</p>
      <Form submit="Start the plan" onSubmit={async () => { await api('/cash/settings', 'PUT', { start: { date, cents: amount(cents, 'the balance') } }); done(); }} danger={<FileButton onFile={load} />}>
        <div className="two"><Field label="Start on"><input type="date" required value={date} onChange={(e) => setDate(e.target.value)} /></Field><Field label="Balance that day"><input inputMode="decimal" required value={cents} onChange={(e) => setCents(e.target.value)} /></Field></div>
      </Form>
    </Card>
  );
}

function Plan({ data, what, whatError, drop, setDrop, reload, load }: any) {
  const now = data.today, thisYear = +now.slice(0, 4), first = data.years[0].year, last = data.years.at(-1).year;
  // Late in December, with nothing left this year, next year is the useful one.
  const busy = data.years.find((y: any) => y.year >= thisYear && y.rows.some((r: any) => r.date >= now && r.kind !== 'initial'));
  const [pick, setPick] = useState<number | 'all'>(busy?.year ?? last), [open, setOpen] = useState<Open>(null), [err, setErr] = useState('');
  const shown = what ?? data, y = pick === 'all' ? null : shown.years.find((q: any) => q.year === pick) ?? shown.years.at(-1), year = y?.year;
  const close = () => setOpen(null), saved = () => { close(); reload(); };
  // A double click asks for one year, not two.
  const addYear = (e: MouseEvent) => { if (e.detail > 1) return; api('/cash/years', 'POST', { year: last + 1 }).then((r) => { setErr(''); reload(); setPick(r.year); }, (x) => setErr(x.message)); };
  const count = data.events.filter((x: any) => +x.date.slice(0, 4) === last).length;
  const dropYear = async () => { await api(`/cash/years/${last}`, 'DELETE'); setErr(''); if (pick === last || last - 1 === first) setPick(last - 1); reload(); };
  // Real balances can't be in the future, so a later year shows this one's. There are none before the plan starts.
  const real = data.years.filter((q: any) => q.year <= Math.min(year ?? thisYear, thisYear)).at(-1), { fund, loan: owed } = data.follow;
  const types = !fund || (data.settings.loan && !owed);
  const vest = data.stocks.map((s: any) => s.symbol).join(' and ');
  const buttons = (
    <div className="row what"><span id="what-if">What if {vest} is</span><div className="seg" role="group" aria-labelledby="what-if">
      {[0, 0.1, 0.2, 0.3].map((d) => <button key={d} aria-pressed={d === drop} onClick={() => setDrop(d)}>{d ? `Down ${d * 100}%` : `Today${data.stocks.length === 1 && data.stocks[0].price ? `, ${price(data.stocks[0].price)}` : ''}`}</button>)}</div></div>
  );
  return (
    <>
      <header className="top"><h1 className="page">Cash plan</h1><div className="row">
        {fund && <a className="button primary" href="#/checkin">Update balances</a>}{real && types && <button className={fund ? '' : 'primary'} onClick={() => setOpen({ is: 'real' })}>Enter real balance</button>}<button onClick={() => setOpen({ is: 'loan' })}>{data.settings.loan ? 'Edit loan' : 'Add a loan'}</button>
        <button onClick={() => setOpen({ is: 'settings' })}>Plan settings</button>
        <Menu label="More"><a className="button" href="/api/cash/export">Save to a file</a><FileButton onFile={load} />{last > first && last > thisYear && <Confirm label={`Remove ${last}`} sure={count ? `Remove ${last} and its ${count} ${count === 1 ? 'event' : 'events'}` : `Really remove ${last}`} onConfirm={dropYear} />}</Menu>
      </div></header>
      {(fund || owed) && <p className="follows">{fund && <>The balance follows <a href={`#/account/${fund.accountId}`}>{fund.label}</a>, last updated {day(fund.asOf)}. </>}{owed && <>The loan follows <a href={`#/account/${owed.accountId}`}>{owed.label}</a>, last updated {day(owed.asOf)}.</>}</p>}
      {err && <Notice tone="bad">{err}</Notice>}{whatError && <Notice tone="bad">{whatError}</Notice>}
      {data.stocks.filter((s: any) => s.price === null).map((s: any) => <Notice key={s.key} tone="warn">There is no price for {s.symbol} yet, so its vests count as $0. <button className="link" onClick={() => setOpen({ is: 'price', symbol: s.symbol })}>Enter a price</button></Notice>)}
      <Card>
        <div className="seg" role="group" aria-label="Year">{data.years.map((q: any) => <button key={q.year} aria-pressed={q.year === year} onClick={() => setPick(q.year)}>{q.year}</button>)}{first !== last && <button aria-pressed={pick === 'all'} onClick={() => setPick('all')}>All years</button>}<button onClick={addYear} title={`Copies ${last}’s events, except projects and loan payments`}>+ {last + 1}</button></div>
        {y ? <YearTop onSee={() => setOpen({ is: 'real' })} y={y} base={what ? data.years.find((q: any) => q.year === year) : null} data={data} /> : <AllTop r={shown} loan={data.settings.loan} />}
        {data.stocks.length > 0 && buttons}
      </Card>
      {y ? <Events key={year} y={y} data={data} setOpen={setOpen} reload={reload} /> : <YearTable r={shown} loan={data.settings.loan} pick={setPick} />}
      <Projects data={data} setOpen={setOpen} />
      {open?.is === 'event' && <EventDialog data={data} year={year ?? thisYear} event={open.event} fill={open.fill} close={close} saved={saved} />}
      {open?.is === 'real' && real && <Dialog title="Compare with your real balance" onClose={close}><Checks year={real.year} data={data} reload={reload} setOpen={setOpen} /></Dialog>}
      {open?.is === 'loan' && <LoanDialog loan={data.settings.loan} from={owed} close={close} saved={saved} />}
      {open?.is === 'project' && <ProjectDialog project={open.project} close={close} saved={saved} />}
      {open?.is === 'settings' && <SettingsDialog data={data} year={year ?? last} close={close} saved={saved} />}
      {open?.is === 'price' && <PriceDialog symbol={open.symbol} close={close} saved={saved} />}
    </>
  );
}

const lowOf = (y: any) => y.ahead ?? y.low;
const after = (p: any) => (p.name === 'Starting balance' ? `${short(p.date)}, at the start` : p.name ? `${short(p.date)}, after ${p.name}` : 'today');
const events = (n: number) => `${n} ${n === 1 ? 'event' : 'events'}`;
const underNote = (u: any, cushion: number) => (u.today ? `Below your ${money(cushion)} cushion today${u.count > 1 ? `, and after ${events(u.count - 1)} still to come` : ''}.` : `Below your ${money(cushion)} cushion after ${events(u.count)}, first on ${short(u.first)}.`);
const gap = (y: any) => { const left = y.target.cents - y.end; return left > 0 ? `${y.target.name} costs ${money(y.target.cents)}, which is ${money(left)} more than ${y.year} ends with.` : `${y.year} ends with enough for ${y.target.name}, with ${money(-left)} to spare.`; };

function YearTop({ y, base, data, onSee }: any) {
  const mine = data.checks.filter((c: any) => c.of === 'fund' && +c.date.slice(0, 4) === y.year), off = mine.reduce((s: number, c: any) => s + c.cents - c.planned, 0);
  const low = lowOf(y), cushion = data.settings.cushion, steps = (q: any) => q.rows.map((r: any) => ({ date: r.date, v: r.balance })), loan = data.settings.loan;
  return (
    <>
      <div className="hero"><div><span className="muted">{y.ahead ? `Lowest point left in ${y.year}` : `Lowest point in ${y.year}`}</span><h1 className={low.cents < cushion ? 'bad-text' : ''}>{money(low.cents)}</h1><p>{after(low)}</p></div>
        <dl className="stats"><div><dt>Starts at</dt><dd>{money(y.start)}</dd></div><div><dt>Ends at</dt><dd>{money(y.end)}</dd></div><div><dt>Total money in</dt><dd>{money(y.saved)}</dd></div>{!!y.loanStart && <div><dt>{loan?.name}</dt><dd>{money(y.loanStart)} → {y.loanEnd ? money(y.loanEnd) : 'paid off'}</dd></div>}</dl></div>
      <CashChart year={y.year} steps={steps(y)} ghost={base ? steps(base) : null} low={{ date: low.date, v: low.cents }} cushion={cushion} />
      {y.year >= +data.today.slice(0, 4) && cushion > 0 && (y.under ? <Notice tone="bad">{underNote(y.under, cushion)}</Notice> : <Notice tone="good">Stays above your {money(cushion)} cushion{y.ahead ? ' for the rest of the year' : ' all year'}.</Notice>)}
      {y.target && <Notice>{gap(y)}</Notice>}
      {off !== 0 && <p className="sofar">So far you have <b>{money(Math.abs(off))} {off < 0 ? 'less' : 'more'}</b> than the events add up to. <button className="link" onClick={onSee}>See each comparison</button></p>}
    </>
  );
}

function AllTop({ r, loan }: any) {
  const end = r.years.at(-1), t = r.years.find((y: any) => y.target);
  return (
    <>
      <span className="muted">{end.main} at the end of {end.year}</span><h1>{money(end.end)}</h1>
      <YearsChart years={r.years.map((y: any) => ({ year: y.year, end: y.end, low: y.low.cents }))} target={t ? { ...t.target, year: t.year } : null} />
      {r.payoff && loan && <Notice tone="good">{loan.name} is paid off on {day(r.payoff)}. After that, its payments stay in the fund.</Notice>}
      {t && <Notice>{gap(t)}</Notice>}
    </>
  );
}

function YearTable({ r, loan, pick }: any) {
  return (
    <Card title="Year by year"><div className="scroll"><table className="cash"><thead><tr><th>Year</th><th className="n">Starts at</th><th className="n">Lowest point</th><th className="n">Ends at</th><th className="n">Total money in</th>{loan && <th className="n">{loan.name}</th>}</tr></thead>
      <tbody>{r.years.map((y: any) => <tr key={y.year}><td><button className="link" onClick={() => pick(y.year)}>{y.year}</button></td><td className="n">{money(y.start)}</td><td className="n"><b>{money(y.low.cents)}</b><small className="muted">{short(y.low.date)}</small></td><td className="n">{money(y.end)}</td><td className="n">{money(y.saved)}</td>{loan && <td className="n">{y.loanEnd === 0 ? 'Paid off' : money(y.loanEnd)}</td>}</tr>)}</tbody></table></div>
      <p className="muted small">Each year starts from the one before, so a change in one year carries into every later one.</p></Card>
  );
}

/** A real balance, of the fund or of the loan. */
const isReal = (r: any) => r.kind === 'check' || r.kind === 'loan';
/** Four icons: money in, money out, a project and a loan payment. The starting balance and real balances have none. */
const ICONS = { in: 'M12 5v14M5 12h14', out: 'M5 12h14', loan: 'M4 7h16v10H4zM4 11h16', project: 'M4 11l8-7 8 7M6 10v9h12v-9' };
const iconOf = (r: any): keyof typeof ICONS => (r.kind === 'project' ? 'project' : ['scheduled', 'payment', 'extra'].includes(r.kind) ? 'loan' : r.cents < 0 ? 'out' : 'in');
const RowIcon = ({ r }: any) => (r.kind === 'initial' || isReal(r) ? null : <i className="what-row" aria-hidden="true"><svg viewBox="0 0 24 24" width="15" height="15" fill="none" stroke="currentColor" strokeWidth="2.2" strokeLinecap="round" strokeLinejoin="round"><path d={ICONS[iconOf(r)]} /></svg></i>);
function rowNote(r: any, y: any, first: number) {
  if (r.kind === 'initial') return y.year > first ? `Carried over from ${y.year - 1}` : null;
  if (isReal(r)) return `${r.from ? `From ${r.from}. ` : ''}Plan said ${money(r.planned)}`;
  if (r.kind === 'vest') return `${qty(r.shares)} shares × ${price(r.price)} × ${pct(r.keep, 0)}`;
  if (r.notNeeded) return 'The loan is already paid off';
  return [r.interest && `${money(r.interest)} interest`, r.paysOff && 'pays off the loan', r.kind === 'project' && 'Cost from Projects'].filter(Boolean).join(', ') || null;
}

/** Dragging a row to another place in the year, by its handle or with the arrow keys. */
function useMove(y: any, today: string, move: (r: any, date: string) => void) {
  const table = useRef<HTMLTableElement>(null), pointer = useRef<number | null>(null), [held, setHeld] = useState<{ i: number; gap: number; top: number } | null>(null);
  const to = held && dropDate(y.rows, held.i, held.gap, today);
  const hold = (i: number, gap: number) => {
    const t = table.current!, row = t.tBodies[0].rows[gap];
    setHeld({ i, gap, top: t.offsetTop + (row ? row.offsetTop : t.offsetHeight) });
  };
  const follow = (i: number) => hold(i, [...table.current!.tBodies[0].rows].filter((r) => { const b = r.getBoundingClientRect(); return b.top + b.height / 2 < pointer.current!; }).length);
  const stop = () => { pointer.current = null; setHeld(null); };
  const drop = () => { if (held && to && to !== y.rows[held.i].date) move(y.rows[held.i], to); stop(); };
  // Near the top or bottom of the window, the page scrolls along.
  const dragging = held && pointer.current !== null ? held.i : null;
  useEffect(() => {
    if (dragging === null) return;
    let frame = requestAnimationFrame(function step() {
      const at = pointer.current, by = at === null ? 0 : at < 110 ? -10 : at > innerHeight - 70 ? 10 : 0, was = scrollY;
      if (by) { scrollBy(0, by); if (scrollY !== was) follow(dragging); }
      frame = requestAnimationFrame(step);
    });
    return () => cancelAnimationFrame(frame);
  }, [dragging]);
  const keys = (i: number) => (e: KeyboardEvent) => {
    const step = { ArrowUp: -1, ArrowDown: 1 }[e.key];
    if (step) {
      let gap = (held?.gap ?? (step < 0 ? i : i + 1)) + step;
      if (gap === i || gap === i + 1) gap = step < 0 ? i : i + 1;
      if (gap >= 1 && gap <= y.rows.length) hold(i, gap);
    } else if (held && (e.key === 'Enter' || e.key === ' ')) drop();
    else if (held && e.key === 'Escape') stop();
    else return;
    e.preventDefault();
  };
  const handle = (r: any, i: number) => (
    <button className="grip" aria-label={`Move ${r.name}, ${short(r.date)}`} title="Drag to another date, or use the arrow keys and Enter" onKeyDown={keys(i)} onBlur={stop}
      onPointerDown={(e) => { if (e.button) return; e.preventDefault(); e.currentTarget.focus({ preventScroll: true }); e.currentTarget.setPointerCapture(e.pointerId); pointer.current = e.clientY; hold(i, i); }}
      onPointerMove={(e) => { if (pointer.current !== null) { pointer.current = e.clientY; follow(i); } }} onPointerUp={() => { if (pointer.current !== null) drop(); }} onPointerCancel={stop}><span aria-hidden="true">⠿</span></button>
  );
  const line = <div role="status">{held && to && <div className="dropline" style={{ top: held.top }}><span>{to === y.rows[held.i].date ? 'Stays on' : `${y.rows[held.i].name} to`} {short(to)}</span></div>}</div>;
  return { table, handle, line, held: held?.i };
}

function Events({ y, data, setOpen, reload }: any) {
  const events = new Map<number, any>(data.events.map((e: any) => [e.id, e])), cushion = data.settings.cushion, low = lowOf(y), loan = data.settings.loan;
  const lowest = y.rows.findLastIndex((r: any) => r.kind !== 'loan' && r.date === low.date && r.balance === low.cents);
  const mine = (r: any) => events.has(r.id) && !isReal(r);
  const edit = (r: any) => (r.kind === 'scheduled' ? () => setOpen({ is: 'loan' }) : mine(r) ? () => setOpen({ is: 'event', event: events.get(r.id) }) : null);
  const [moved, setMoved] = useState<{ id: number; from: string; to: string } | null>(null), [err, setErr] = useState('');
  const put = (id: number, date: string, next: typeof moved) => api(`/cash/events/${id}/date`, 'PUT', { date }).then(() => { setErr(''); setMoved(next); reload(); }, (e) => setErr(e.message));
  const { table, handle, line, held } = useMove(y, data.today, (r, to) => put(r.id, to, { id: r.id, from: r.date, to }));
  return (
    <Card title={`${y.year} plan`} action={<button className="primary" onClick={() => setOpen({ is: 'event' })}>Add event</button>}>
      {err && <Notice tone="bad">{err}</Notice>}
      <div className="drops"><div className="scroll"><table ref={table} className="cash year"><thead><tr><th>Date</th><th>Event</th><th className="n">Amount</th><th className="n">{y.main}</th>{y.side && <th className="n">{y.side}</th>}<th className="n">Total money in</th>{!!y.loanStart && <th className="n">{loan?.name}</th>}</tr></thead>
        <tbody>{y.rows.map((r: any, i: number) => { const go = edit(r), note = rowNote(r, y, data.years[0].year), undo = mine(r) && moved?.id === r.id && moved?.to === r.date ? moved : null; return (
          <tr key={`${r.kind} ${r.id ?? r.date}`} className={[isReal(r) ? 'real' : r.cents < 0 ? 'out' : r.cents > 0 ? 'in' : '', i > 0 && y.rows[i - 1].date.slice(0, 7) !== r.date.slice(0, 7) && 'month', r.date < data.today && 'passed', i === held && 'held'].filter(Boolean).join(' ')}>
            <td className="nowrap">{mine(r) && handle(r, i)}{short(r.date)}</td><td><RowIcon r={r} />{go ? <button className="link plain" onClick={go}>{r.name}</button> : r.name}{i === lowest && <span className="tag">Lowest point</span>}{note && <small className="muted">{note}</small>}{undo && <small role="status">Moved from {short(undo.from)}. <button className="link" onClick={() => put(r.id, undo.from, null)}>Undo</button></small>}</td>
            <td className="n">{r.kind !== 'loan' && r.kind !== 'initial' && <span className="amt">{signed(r.cents)}</span>}</td><td className={`n ${r.balance < cushion ? 'bad-text' : ''}`}>{i === lowest ? <b>{money(r.balance)}</b> : money(r.balance)}</td>{y.side && <td className="n">{money(r.side)}</td>}<td className="n">{money(r.saved)}</td>{!!y.loanStart && <td className="n">{money(r.loan)}</td>}
          </tr>); })}</tbody></table></div>{line}</div>
      <p className="muted small">Drag an event by its handle to move it to another month.</p>
    </Card>
  );
}

function Checks({ year, data, reload, setOpen }: any) {
  const now = data.today, last = `${year}-12-31`, [date, setDate] = useState(last < now ? last : now), [cents, setCents] = useState(''), { fund: f, loan: l } = data.follow, [of, setOf] = useState<'fund' | 'loan'>(f ? 'loan' : 'fund');
  const types = [!f && 'fund', data.settings.loan && !l && 'loan'].filter(Boolean);
  // The list follows the date, so a balance from another year shows up once it's saved.
  const byYear = (n: number) => data.years.find((q: any) => q.year === n), y = byYear(+date.slice(0, 4)) ?? byYear(year), checks = data.checks.filter((c: any) => +c.date.slice(0, 4) === y.year);
  const said = of === 'fund' ? y.rows.filter((r: any) => r.date <= date).at(-1)?.balance : y.rows.filter((r: any) => r.date <= date).at(-1)?.loan;
  const fund = checks.filter((c: any) => c.of === 'fund'), off = fund.reduce((s: number, c: any) => s + c.cents - c.planned, 0), worst = fund.reduce((m: any, c: any) => (Math.abs(c.cents - c.planned) > Math.abs((m?.cents ?? 0) - (m?.planned ?? 0)) ? c : m), null);
  return (
    <>
      {fund.length > 0 && off !== 0 && <p>So far you have <b>{money(Math.abs(off))} {off < 0 ? 'less' : 'more'}</b> than the events add up to.{fund.length > 1 && worst && ` The biggest gap is ${money(Math.abs(worst.cents - worst.planned))} on ${short(worst.date)}.`}</p>}
      {(f || l) && <p>{f && <>The balance comes from <a href={`#/account/${f.accountId}`}>{f.label}</a> since {day(f.since)}. </>}{l && <>The loan comes from <a href={`#/account/${l.accountId}`}>{l.label}</a> since {day(l.since)}.</>} Update them there.</p>}
      {types.length > 0 && <Form submit="Save balance" onSubmit={async () => { await api('/cash/checks', 'POST', { date, of, cents: amount(cents, 'the balance') }); setCents(''); reload(); }}>
        <div className="row bottom">{data.settings.loan && <Field label="Balance of"><select value={of} onChange={(e) => setOf(e.target.value as 'fund')}>{!f && <option value="fund">{y.main}</option>}{!l && <option value="loan">{data.settings.loan.name}</option>}</select></Field>}
          <Field label="At the end of"><input type="date" required max={now} value={date} onChange={(e) => setDate(e.target.value)} /></Field><Field label="Real balance"><input data-first inputMode="decimal" required placeholder={said == null ? undefined : `Plan says ${money(said)}`} value={cents} onChange={(e) => setCents(e.target.value)} /></Field></div>
      </Form>}
      {checks.length > 0 && <div className="scroll"><table className="cash"><thead><tr><th>Date</th><th>Balance of</th><th className="n">Plan said</th><th className="n">Real balance</th><th className="n">Difference</th><th /></tr></thead>
        <tbody>{checks.map((c: any) => { const d = c.cents - (c.planned ?? c.cents); return <tr key={c.id}><td className="nowrap">{short(c.date)}</td><td>{c.of === 'loan' ? data.settings.loan?.name ?? 'Loan' : y.main}</td><td className="n">{money(c.planned)}</td><td className="n"><b>{money(c.cents)}</b></td><td className={`n ${c.of === 'fund' && Math.abs(d) >= 100000 ? 'bad-text' : ''}`}>{signed(d)}</td>
          <td className="n">{c.of === 'fund' && Math.abs(d) >= 100000 && <><button className="link" onClick={() => setOpen({ is: 'event', fill: { date: c.date, cents: d } })}>Add what’s missing</button>{' · '}</>}{c.from ? <a href={`#/account/${c.accountId}`}>See account</a> : <Confirm label="Delete" sure="Really delete" onConfirm={async () => { await api(`/cash/checks/${c.id}`, 'DELETE'); reload(); }} />}</td></tr>; })}</tbody></table></div>}
      <p className="muted small">After each one, the running balance continues from the real figure.</p>
    </>
  );
}

function Projects({ data, setOpen }: any) {
  let total = 0;
  return (
    <Card title="Projects" action={<button onClick={() => setOpen({ is: 'project' })}>Add project</button>}>
      {data.projects.length ? <div className="scroll"><table className="miles"><thead><tr><th>Project</th><th>When</th><th className="n">Cost</th><th className="n">Total spent</th></tr></thead><tbody>{data.projects.map((p: any) => { total += p.cents; return (
        <tr key={p.id}><td><button className="link" onClick={() => setOpen({ is: 'project', project: p })}>{p.name}</button></td><td>{p.done ? '✓ Done' : p.date ? day(p.date) : <button className="link" onClick={() => setOpen({ is: 'event', fill: { kind: 'project', projectId: p.id } })}>Add to a year</button>}</td><td className="n">{money(p.cents)}</td><td className="n">{money(total)}</td></tr>); })}</tbody></table></div>
        : <p className="muted">List home projects and what they cost, then give each one a date in the plan.</p>}
    </Card>
  );
}

const TABS = [['amount', 'Amount'], ['vest', 'Stock vest'], ['extra', 'Loan'], ['project', 'Project'], ['move', 'Between funds']] as const;
function EventDialog({ data, year, event: e, fill, close, saved }: any) {
  const from = e ?? fill ?? {}, side = data.years.some((y: any) => y.side), one = data.stocks[0];
  const [kind, setKind] = useState<string>(from.kind ?? 'amount'), [out, setOut] = useState((from.cents ?? -1) < 0), [months, setMonths] = useState('1');
  const recent = data.events.filter((x: any) => x.kind === 'vest').at(-1);
  const [f, setF] = useState({ date: from.date ?? (year === +data.today.slice(0, 4) ? data.today : `${year}-01-01`), name: e?.name ?? '', cents: dollars(from.cents == null ? null : Math.abs(from.cents)), symbol: data.stocks.find((s: any) => s.key === e?.key)?.symbol ?? one?.symbol ?? '', shares: e?.shares ? String(e.shares) : '', keep: e?.keep ?? recent?.keep ? percent(e?.keep ?? recent.keep) : '', projectId: String(e?.project_id ?? from.projectId ?? '') });
  const set = (k: string) => (x: any) => setF({ ...f, [k]: x.target.value });
  const payload = () => {
    const b: any = { date: f.date, kind, name: f.name };
    if (kind === 'vest') { const shares = Number(f.shares.replace(/,/g, '')); if (!(shares > 0)) throw new Error('Enter the number of shares.'); return { ...b, symbol: f.symbol, shares, keep: share(f.keep, 'what you keep after tax') }; }
    if (kind === 'project') { if (!f.projectId) throw new Error('Choose a project.'); return { date: f.date, kind, projectId: +f.projectId }; }
    return { ...b, cents: Math.abs(amount(f.cents)) * (kind === 'amount' && out ? -1 : 1) };
  };
  const [live, setLive] = useState<any>(null), key = JSON.stringify([f, kind, out]);
  useEffect(() => {
    let on = true, b: any;
    setLive(null);
    try { b = payload(); } catch { return; }
    if (!b.name && kind === 'amount') b.name = 'New event';
    const t = setTimeout(() => api('/cash/try', 'POST', { ...(e && { id: e.id }), event: b }).then((r) => on && setLive(r), () => {}), 250);
    return () => { on = false; clearTimeout(t); };
  }, [key]);
  const low = live?.years.find((y: any) => y.year === +f.date.slice(0, 4)), free = data.projects.filter((p: any) => p.id === e?.project_id || (!p.done && !p.eventId));
  const tabs = TABS.filter(([k]) => (k !== 'extra' || data.settings.loan || kind === 'extra' || kind === 'payment') && (k !== 'move' || side || kind === 'move') && (k !== 'project' || data.projects.length));
  return (
    <Dialog title={e ? `Edit ${e.name}` : 'Add event'} onClose={close}>
      <div className="seg" role="group" aria-label="Kind of event">{tabs.map(([k, l]) => <button key={k} type="button" aria-pressed={k === kind || (k === 'extra' && kind === 'payment')} onClick={() => setKind(k)}>{l}</button>)}</div>
      <Form submit={e ? 'Save event' : 'Add event'} onSubmit={async () => {
        const n = Number(months);
        if (!e && kind !== 'project' && !(Number.isInteger(n) && n >= 1 && n <= 120)) throw new Error('Repeat for 1 to 120 months.');
        await api(e ? `/cash/events/${e.id}` : '/cash/events', e ? 'PUT' : 'POST', { ...payload(), ...(!e && kind !== 'project' && { months: n }) }); saved();
      }} danger={e && <Confirm label="Delete" sure="Really delete" onConfirm={async () => { await api(`/cash/events/${e.id}`, 'DELETE'); saved(); }} />}>
        {kind === 'project' ? <Field label="Project" hint="Its cost comes from Projects."><select value={f.projectId} onChange={set('projectId')}><option value="">Choose one</option>{free.map((p: any) => <option key={p.id} value={p.id}>{p.name}, {money(p.cents)}</option>)}</select></Field>
          : <Field label={kind === 'amount' ? 'What for' : 'Name'}><input autoFocus required={kind === 'amount'} maxLength={200} placeholder={{ vest: 'RSU', extra: 'Extra loan payment', payment: 'Loan payment' }[kind]} value={f.name} onChange={set('name')} /></Field>}
        {kind === 'amount' && <div className="seg" role="group" aria-label="Direction"><button type="button" aria-pressed={!out} onClick={() => setOut(false)}>Money in</button><button type="button" aria-pressed={out} onClick={() => setOut(true)}>Money out</button></div>}
        {(kind === 'extra' || kind === 'payment') && <label className="check"><input type="checkbox" checked={kind === 'payment'} onChange={(x) => setKind(x.target.checked ? 'payment' : 'extra')} />Includes interest, like a regular payment</label>}
        <div className="two"><Field label="Date"><input type="date" required value={f.date} onChange={set('date')} /></Field>{kind === 'vest' ? <Field label="Shares"><input inputMode="decimal" required value={f.shares} onChange={set('shares')} /></Field> : kind !== 'project' && <Field label="Amount"><input inputMode="decimal" required value={f.cents} onChange={set('cents')} /></Field>}</div>
        {kind === 'vest' && <div className="two"><Field label="Ticker" hint="Uses the latest price until the day it vests."><input required value={f.symbol} onChange={set('symbol')} /></Field><Field label="Kept after tax, %"><input inputMode="decimal" required value={f.keep} onChange={set('keep')} /></Field></div>}
        {!e && kind !== 'project' && <Field label="Repeat monthly, for how many months" hint="1 adds it once."><input inputMode="numeric" value={months} onChange={(x) => setMonths(x.target.value)} /></Field>}
        {live?.event && <Notice>{kind === 'vest' && live.event.price === null ? 'There is no price for this ticker yet, so it counts as $0. ' : ''}{live.event.notNeeded ? 'The loan is already paid off by then. ' : `${money(live.event.cents)}, leaving ${money(live.event.balance)}. `}{low?.before && low.before.cents !== low.after.cents ? `The lowest point in ${low.year} goes from ${money(low.before.cents)} to ${money(low.after.cents)}, on ${short(low.after.date)}.` : low && `The lowest point in ${low.year} stays at ${money(low.after.cents)}.`}</Notice>}
      </Form>
    </Dialog>
  );
}

function LoanDialog({ loan, from, close, saved }: any) {
  const terms = from?.terms;
  const [f, setF] = useState({ name: loan?.name ?? '', cents: dollars(loan?.cents), date: loan?.date ?? todayIso(), rate: loan ? percent(loan.rate) : '', payment: dollars(loan?.payment), paymentName: loan?.paymentName ?? 'Loan payment', next: loan?.next ?? '', number: String(loan?.number ?? 1) });
  const set = (k: string) => (x: any) => setF({ ...f, [k]: x.target.value });
  const payload = () => ({ name: f.name, cents: amount(f.cents, 'the principal'), date: f.date, rate: share(f.rate, 'the rate'), payment: amount(f.payment, 'the payment'), paymentName: f.paymentName, next: f.next, number: Number(f.number) });
  const [payoff, setPayoff] = useState<string | null>(null), key = JSON.stringify(f);
  useEffect(() => {
    let on = true, b: any;
    setPayoff(null);
    try { b = payload(); } catch { return; }
    const t = setTimeout(() => api('/cash/try', 'POST', { loan: b }).then((r) => on && setPayoff(r.payoff), () => {}), 250);
    return () => { on = false; clearTimeout(t); };
  }, [key]);
  return (
    <Dialog title={loan ? 'Edit loan' : 'Add a loan'} onClose={close}>
      <Form submit="Save loan" onSubmit={async () => { await api('/cash/settings', 'PUT', { loan: payload() }); saved(); }} danger={loan && <Confirm label="Remove loan" sure="Really remove" onConfirm={async () => { await api('/cash/settings', 'PUT', { loan: null }); saved(); }} />}>
        <Field label="Loan"><input required value={f.name} onChange={set('name')} /></Field>
        <div className="two"><Field label="Principal"><input inputMode="decimal" required value={f.cents} onChange={set('cents')} /></Field><Field label="Owed at the end of"><input type="date" required value={f.date} onChange={set('date')} /></Field></div>
        {terms ? <Notice>Its rate, payment and day of the month come from <a href={`#/account/${from.accountId}`}>{from.label}</a>: {money(terms.payment, true)} on day {terms.day}, at {percent(terms.rate)}%. Change them there.</Notice> : <div className="two"><Field label="Yearly rate, %"><input inputMode="decimal" required value={f.rate} onChange={set('rate')} /></Field><Field label="Monthly payment"><input inputMode="decimal" required value={f.payment} onChange={set('payment')} /></Field></div>}
        <div className="two"><Field label="Monthly from" hint={terms ? 'Only its month counts. The day comes from the account.' : 'Payments repeat on this day of the month.'}><input type="date" required value={f.next} onChange={set('next')} /></Field><Field label="Number of that payment"><input type="number" min={1} max={10000} required value={f.number} onChange={set('number')} /></Field></div>
        <Field label="Call payments"><input required value={f.paymentName} onChange={set('paymentName')} /></Field>
        {payoff && <Notice>With this plan, it’s paid off on {day(payoff)}.</Notice>}
      </Form>
    </Dialog>
  );
}

const link = (v: string) => { if (!v) return null; const [accountId, key] = JSON.parse(v); return { accountId, key }; };
function SettingsDialog({ data, year, close, saved }: any) {
  const s = data.settings, y = data.years.find((q: any) => q.year === year), t = s.years[year]?.target, linked = data.projects.find((p: any) => p.id === t?.projectId);
  const [f, setF] = useState({ date: s.start.date, start: dollars(s.start.cents), cushion: dollars(s.cushion), main: y.main, side: y.side ?? '', pick: linked ? String(linked.id) : t ? 'other' : '', goal: linked ? '' : t?.name ?? '', cost: linked ? '' : dollars(t?.cents) });
  const now = data.follow, id = (l: any) => (l ? JSON.stringify([l.accountId, l.key ?? null]) : ''), [fund, setFund] = useState(id(now.fund)), [owed, setOwed] = useState(id(now.loan));
  const project = data.projects.find((p: any) => String(p.id) === f.pick);
  const set = (k: string) => (x: any) => setF({ ...f, [k]: x.target.value });
  return (
    <Dialog title="Plan settings" onClose={close}>
      <Form submit="Save settings" onSubmit={async () => {
        const target = project ? { name: project.name, cents: project.cents, projectId: project.id } : f.pick ? { name: f.goal.trim(), cents: Math.abs(amount(f.cost, 'the cost')) } : null;
        await api('/cash/settings', 'PUT', { start: { date: f.date, cents: amount(f.start, 'the balance') }, cushion: amount(f.cushion || '0', 'the cushion'), years: { ...s.years, [year]: { main: f.main.trim(), side: f.side.trim() || null, target } }, ...((fund !== id(now.fund) || owed !== id(now.loan)) && { follow: { fund: link(fund), loan: owed ? { accountId: link(owed)!.accountId } : null } }) }); saved();
      }}>
        <div className="two"><Field label="The plan starts on"><input type="date" required value={f.date} onChange={set('date')} /></Field><Field label="Balance that day"><input inputMode="decimal" required value={f.start} onChange={set('start')} /></Field></div>
        <h3>From your accounts</h3>
        <Field label="Balance" hint={fund ? 'Whenever you update it, the plan carries on from the real figure. Balances you typed before stay as they are.' : 'Choose an account, or one holding in it, and you won’t have to type its balance here.'}><select value={fund} onChange={(e) => setFund(e.target.value)}><option value="">None, I type it here</option>{now.funds.map((x: any) => <option key={id(x)} value={id(x)}>{x.label}{x.cents !== null && `, ${money(x.cents)}`}</option>)}</select></Field>
        {s.loan && <Field label="Loan" hint={owed ? 'Its balance comes from the account. So do its rate and payment, if monthly payments are set up there.' : undefined}><select value={owed} onChange={(e) => setOwed(e.target.value)}><option value="">None, I type it here</option>{now.loans.map((x: any) => <option key={id(x)} value={id(x)}>{x.label}</option>)}</select></Field>}
        <h3>The plan</h3>
        <Field label="Cushion" hint="You get a warning when the balance goes below this."><input inputMode="decimal" value={f.cushion} onChange={set('cushion')} /></Field>
        <h3>Only for {year}</h3>
        <div className="two"><Field label="Name of the fund"><input required value={f.main} onChange={set('main')} /></Field><Field label="Second fund (optional)"><input value={f.side} onChange={set('side')} /></Field></div>
        <Field label="Saving for" hint={project ? project.done || (project.date && +project.date.slice(0, 4) <= year) ? 'This project is done or has a date in the plan, so its cost is already in the balance.' : `Its cost, ${money(project.cents)}, comes from Projects.` : undefined}><select value={f.pick} onChange={set('pick')}><option value="">Nothing in particular</option>{data.projects.filter((p: any) => !p.done || p.id === linked?.id).map((p: any) => <option key={p.id} value={p.id}>{p.name}, {money(p.cents)}</option>)}<option value="other">Something else</option></select></Field>
        {f.pick === 'other' && <div className="two"><Field label="What it is"><input required value={f.goal} onChange={set('goal')} /></Field><Field label="What it costs"><input inputMode="decimal" required value={f.cost} onChange={set('cost')} /></Field></div>}
      </Form>
    </Dialog>
  );
}

function PriceDialog({ symbol, close, saved }: any) {
  const [p, setP] = useState('');
  return <Dialog title={`Price of ${symbol}`} onClose={close}><Form submit="Save price" onSubmit={async () => { const n = Number(p.replace(/[$,\s]/g, '')); if (!(n > 0)) throw new Error('Enter a price in dollars.'); await api('/cash/price', 'PUT', { symbol, price: n }); saved(); }}><Field label="Price today" hint="If daily prices are on in Settings, this updates by itself."><input autoFocus inputMode="decimal" required value={p} onChange={(e) => setP(e.target.value)} /></Field></Form></Dialog>;
}
