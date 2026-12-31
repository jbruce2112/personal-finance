import { useEffect, useRef, useState } from 'react';
import { Meter, PlanChart } from '../charts';
import { api, day, isDebt, money, pct, price, qty, signed, toCents, useApi } from '../lib';
import { Card, Confirm, Dialog, Field, Fold, Form, LoadError, Notice } from '../ui';

type Basis = 'net' | 'investments';
const BASIS: Record<Basis, string> = { investments: 'Investments', net: 'Net worth' };
const clone = <T,>(x: T): T => JSON.parse(JSON.stringify(x));

export function PlanPage() {
  const { data, error, reload } = useApi('/plan'), [id, setId] = useState<number | null>(null), [msg, setMsg] = useState<{ tone: 'good' | 'warn' | 'bad'; text: string } | null>(null);
  if (error) return <LoadError error={error} retry={reload} />;
  if (!data) return null;
  const cur = data.scenarios.find((s: any) => s.id === id) ?? data.scenarios.find((s: any) => s.id === data.track?.scenarioId) ?? data.scenarios[0];
  const create = async (name: string, plan: any) => { const r = await api('/plans', 'POST', { name, plan }); setId(r.id); reload(); };
  const load = async (f: File) => {
    try {
      let body;
      try { body = JSON.parse(await f.text()); } catch { throw new Error('That isn’t a plan file. To import balances or transactions, use the Import page.'); }
      if (!Array.isArray(body?.plans)) throw new Error('That isn’t a plan file. To import balances or transactions, use the Import page.');
      const r = await api('/plans/import', 'POST', { plans: body.plans });
      setId(r.ids[0]); reload();
      setMsg(r.missing.length ? { tone: 'warn', text: `Plans loaded. You have no account called ${r.missing.join(' or ')}, so check the growth and yearly amounts under “What this plan assumes”.` } : { tone: 'good', text: `${r.ids.length === 1 ? 'Plan' : `${r.ids.length} plans`} loaded.` });
    } catch (e) { setMsg({ tone: 'bad', text: (e as Error).message }); }
  };
  const note = msg && <Notice tone={msg.tone}>{msg.text}</Notice>;
  if (!data.accounts.length) return <Card className="empty"><h1>Plan ahead</h1><p className="muted">Projections start from your real balances, so add those first.</p><div className="row"><a className="button primary" href="#/import">Import a file</a></div></Card>;
  if (!cur) return <>{note}<Card className="empty"><h1>See where you’re heading</h1><p className="muted">A plan starts from today’s balances and shows each year ahead. Change what you save, how things grow or when you sell, and compare.</p>
    <div className="row"><button className="primary" onClick={() => create('My plan', data.blank).catch((e) => setMsg({ tone: 'bad', text: e.message }))}>Make a plan</button><FileButton onFile={load} /></div></Card><Goals data={data} results={[]} reload={reload} /></>;
  return <>{note}<Planner key={cur.id} data={data} cur={cur} pick={(n: number) => { setId(n); setMsg(null); }} create={create} load={load} reload={reload} /></>;
}

function FileButton({ onFile }: { onFile: (f: File) => void }) {
  const ref = useRef<HTMLInputElement>(null);
  return <><button onClick={() => ref.current?.click()}>Load a plan file</button><input ref={ref} type="file" hidden accept=".json,application/json" onChange={(e) => { const f = e.target.files?.[0]; if (f) onFile(f); e.target.value = ''; }} /></>;
}

function Planner({ data, cur, pick, create, load, reload }: any) {
  const [draft, setDraft] = useState<any>(cur.plan), [live, setLive] = useState<any>(null), [err, setErr] = useState(''), [busy, setBusy] = useState(false);
  const [basis, setBasis] = useState<Basis>('investments'), [real, setReal] = useState(false), [other, setOther] = useState(0), [naming, setNaming] = useState<'copy' | 'rename' | null>(null);
  const dirty = JSON.stringify(draft) !== JSON.stringify(cur.plan);
  // A saved plan comes back as the new starting point.
  const savedKey = JSON.stringify(cur.plan);
  useEffect(() => { setDraft(cur.plan); }, [savedKey]);
  useEffect(() => {
    if (!dirty) { setLive(null); setErr(''); return; }
    let on = true;
    const t = setTimeout(() => api('/plan/try', 'POST', { plan: draft }).then((r) => { if (on) { setLive(r); setErr(''); } }, (e) => on && setErr(e.message)), 250);
    return () => { on = false; clearTimeout(t); };
  }, [draft, dirty]);
  const act = async (f: () => Promise<unknown>) => { setBusy(true); setErr(''); try { await f(); } catch (e) { setErr((e as Error).message); } finally { setBusy(false); } };

  const r = live ?? cur.result, rows = r.rows, last = rows.at(-1), now = data.now, val = (x: any) => (real ? Math.round(x[basis] / x.inflation) : x[basis]);
  const points = (rs: any[]) => rs.map((x) => ({ date: x.date, v: val(x) }));
  const compare = data.scenarios.find((s: any) => s.id === other && s.id !== cur.id);
  const second = live ? { label: 'Before your changes', result: cur.result } : compare && { label: compare.name, result: compare.result };
  const lines = [{ label: live ? `${cur.name}, with your changes` : cur.name, color: 'var(--c1)', points: points(rows) }, ...(second ? [{ label: second.label, color: 'var(--c2)', points: points(second.result.rows) }] : [])];
  const goals = data.goals.filter((g: any) => g.basis === basis).map((g: any) => ({ label: g.name, color: 'var(--muted)', points: rows.map((x: any) => ({ date: x.date, v: (g.cents * (g.inflate ? x.inflation : 1)) / (real ? x.inflation : 1) })) }));
  const age = (y: number) => (data.birthYear ? `age ${y - data.birthYear}` : null);
  return (
    <>
      <Card>
        <div className="row plan-pick"><div className="seg" role="group" aria-label="Plan">{data.scenarios.map((s: any) => <button key={s.id} aria-pressed={s.id === cur.id} disabled={dirty && s.id !== cur.id} title={dirty && s.id !== cur.id ? 'Save or discard your changes first' : undefined} onClick={() => pick(s.id)}>{s.name}</button>)}</div></div>
        <div className="hero"><div><span className="muted">{BASIS[basis]} at the end of {last.year}{age(last.year) && `, ${age(last.year)}`}</span><h1>{money(val(last))}</h1></div>
          <dl className="stats"><div><dt>Today</dt><dd>{money(now[basis])}</dd></div><div><dt>{pct(draft.withdrawal, draft.withdrawal * 100 % 1 ? 1 : 0)} of investments, a month</dt><dd>{money((real ? last.income / last.inflation : last.income) / 12)}</dd></div></dl></div>
        {r.runsOut && <Notice tone="warn">The money runs out in {r.runsOut}: spending and one-time costs are more than what’s left in cash and investments.</Notice>}
        <div className="row controls"><div className="seg" role="group" aria-label="Measure">{(Object.keys(BASIS) as Basis[]).map((b) => <button key={b} aria-pressed={basis === b} onClick={() => setBasis(b)}>{BASIS[b]}</button>)}</div>
          <label className="check"><input type="checkbox" checked={real} onChange={(e) => setReal(e.target.checked)} /> In today’s money</label>
          {data.scenarios.length > 1 && !live && <label>Compare with <select value={other} onChange={(e) => setOther(+e.target.value)}><option value={0}>Nothing</option>{data.scenarios.filter((s: any) => s.id !== cur.id).map((s: any) => <option key={s.id} value={s.id}>{s.name}</option>)}</select></label>}</div>
        <PlanChart history={{ label: 'So far', color: 'var(--text)', points: data.history.map((x: any) => ({ date: x.date, v: x[basis] })) }} lines={lines} goals={goals} note={(d) => (d > now.date ? age(+d.slice(0, 4)) : null)} />
        <p className="muted small">An estimate, not a forecast. It assumes the same growth every year, and real years vary a lot.</p>
      </Card>

      <div className="cols"><Goals data={data} results={r.goals} reload={reload} endYear={draft.endYear} /><Track data={data} cur={cur} reload={reload} dirty={dirty} /></div>

      <Editor data={data} plan={draft} set={setDraft} />

      <YearTable data={data} rows={rows} real={real} age={age} rate={draft.withdrawal} />

      {data.scenarios.length > 1 && <Card title="All plans"><div className="scroll"><table><thead><tr><th>Plan</th><th className="n">Last year</th><th className="n">Investments then</th><th className="n">Net worth then</th>{data.goals.map((g: any) => <th key={g.id} className="n">{g.name}</th>)}</tr></thead><tbody>
        {data.scenarios.map((s: any) => { const e = s.result.rows.at(-1), k = real ? e.inflation : 1; return <tr key={s.id}><td><b>{s.name}</b>{s.result.runsOut && <small className="muted block">Runs out in {s.result.runsOut}</small>}</td><td className="n">{e.year}</td><td className="n">{money(e.investments / k)}</td><td className="n">{money(e.net / k)}</td>{data.goals.map((g: any) => { const x = s.result.goals.find((q: any) => q.id === g.id); return <td key={g.id} className="n">{x.done ? 'Reached' : x.reached ? x.reached.slice(0, 4) : 'Not reached'}</td>; })}</tr>; })}
      </tbody></table></div></Card>}

      <Card title="Manage plans"><div className="row"><button onClick={() => setNaming('copy')} disabled={dirty}>Duplicate this plan</button><button onClick={() => setNaming('rename')}>Rename</button><button onClick={() => act(() => create('New plan', data.blank))} disabled={dirty}>New blank plan</button><FileButton onFile={load} /><a className="button" href="/api/plans/export" download>Save plans to a file</a>
        <Confirm label="Delete this plan" sure={`Delete ${cur.name}?`} onConfirm={() => api(`/plans/${cur.id}`, 'DELETE').then(reload)} /></div></Card>

      {err && <Notice tone="bad">{err}</Notice>}
      {dirty && <div className="commit"><span className="muted">You’re trying out changes to {cur.name}.</span><button disabled={busy} onClick={() => setDraft(cur.plan)}>Discard</button><button disabled={busy || !!err} onClick={() => setNaming('copy')}>Save as a new plan</button><button className="primary" disabled={busy || !!err} onClick={() => act(async () => { await api(`/plans/${cur.id}`, 'PATCH', { plan: draft }); reload(); })}>Save</button></div>}
      {naming && <NameDialog start={naming === 'rename' ? cur.name : `${cur.name} (copy)`} title={naming === 'rename' ? 'Rename plan' : 'Save as a new plan'} onClose={() => setNaming(null)}
        onSave={async (n: string) => { if (naming === 'rename') { await api(`/plans/${cur.id}`, 'PATCH', { name: n }); reload(); } else await create(n, draft); setNaming(null); }} />}
    </>
  );
}

function NameDialog({ title, start, onClose, onSave }: any) {
  const [n, setN] = useState(start);
  return <Dialog title={title} onClose={onClose}><Form submit="Save" onSubmit={() => onSave(n)}><Field label="Name"><input required maxLength={100} autoFocus value={n} onChange={(e) => setN(e.target.value)} /></Field></Form></Dialog>;
}

// ---- Goals ----
function Goals({ data, results, reload, endYear }: any) {
  const [edit, setEdit] = useState<any>(null);
  return <Card title="Goals" action={<button onClick={() => setEdit({})}>Add a goal</button>}>
    {!data.goals.length && <p className="muted">Pick a target, with a year if you have one in mind, and see whether this plan gets there.</p>}
    {data.goals.map((g: any) => {
      const x = results.find((q: any) => q.id === g.id), have = data.now[g.basis];
      const ok = x && (x.done || (x.margin !== null ? x.margin >= 0 : !!x.reached));
      return <div key={g.id} className="goal"><p className="goal-head"><button className="link" onClick={() => setEdit(g)}><b>{g.name}</b></button><b>{pct(have / g.cents)}</b></p><Meter value={have / g.cents} label={`Progress to ${g.name}`} />
        <p className="small"><span className="muted">{money(have)} of {money(g.cents)} in {BASIS[g.basis as Basis].toLowerCase()}{g.inflate ? ', in today’s money' : ''}{g.year ? `, by ${g.year}` : ''}.</span>
          {x && <span className="block"><b className={ok ? 'up' : 'down'}><span aria-hidden="true">{ok ? '✓' : '✕'}</span> {x.done ? 'Reached' : x.margin !== null ? (x.margin >= 0 ? 'On track' : 'Behind') : x.reached ? 'On track' : 'Not reached'}</b>{' '}
            {x.done ? '' : [x.reached ? `This plan gets there in ${x.reached.slice(0, 4)}.` : `This plan doesn’t get there by ${Math.max(endYear, g.year ?? 0)}.`, x.margin !== null && x.margin < 0 ? `It’s ${money(-x.margin)} short at the end of ${g.year}.` : ''].join(' ')}</span>}</p></div>;
    })}
    {edit && <GoalDialog g={edit} onClose={() => setEdit(null)} onDone={() => { setEdit(null); reload(); }} />}
  </Card>;
}

function GoalDialog({ g, onClose, onDone }: any) {
  const c = g.calc, [f, set] = useState({ name: g.name ?? '', amount: g.cents ? String(g.cents / 100) : '', basis: g.basis ?? 'investments', year: g.year ? String(g.year) : '', inflate: !!g.inflate, use: !!c, spend: c ? String(c.spend / 100) : '', tax: c ? show(c.tax) : '20', rate: c ? show(c.withdrawal) : '4', extra: c ? String(c.extra / 100) : '0' }), up = (p: object) => set({ ...f, ...p });
  const calc = f.use ? { spend: toCents(f.spend) ?? 0, tax: Number(f.tax) / 100, withdrawal: Number(f.rate) / 100, extra: toCents(f.extra || '0') ?? 0 } : null;
  const worked = calc && calc.withdrawal > 0 && calc.tax < 1 ? Math.round(calc.spend / (1 - calc.tax) / calc.withdrawal + calc.extra) : 0;
  return <Dialog title={g.id ? 'Edit goal' : 'Add a goal'} onClose={onClose}><Form submit="Save goal" danger={g.id && <Confirm label="Delete" sure="Delete this goal?" onConfirm={() => api(`/goals/${g.id}`, 'DELETE').then(onDone)} />} onSubmit={async () => {
    const cents = calc ? worked : toCents(f.amount);
    if (!cents || cents < 100) throw new Error(calc ? 'Enter what you spend in a year.' : 'Enter the target as a number.');
    await api(g.id ? `/goals/${g.id}` : '/goals', g.id ? 'PUT' : 'POST', { name: f.name, cents, basis: f.basis, year: f.year ? Number(f.year) : null, inflate: f.inflate, calc });
    onDone();
  }}>
    <Field label="Name"><input required maxLength={100} autoFocus placeholder="Retirement" value={f.name} onChange={(e) => up({ name: e.target.value })} /></Field>
    <label className="check"><input type="checkbox" checked={f.use} onChange={(e) => up({ use: e.target.checked })} /> Work out the target from what I’d spend</label>
    {f.use ? <><div className="two"><Field label="Spending a year, after tax"><input required inputMode="decimal" value={f.spend} onChange={(e) => up({ spend: e.target.value })} /></Field><Field label="Tax on withdrawals (%)"><input type="number" step="any" min="0" max="95" value={f.tax} onChange={(e) => up({ tax: e.target.value })} /></Field>
      <Field label="Safe withdrawal rate (%)"><input type="number" step="any" min="0.1" max="50" value={f.rate} onChange={(e) => up({ rate: e.target.value })} /></Field><Field label="One-time extra"><input inputMode="decimal" value={f.extra} onChange={(e) => up({ extra: e.target.value })} /></Field></div><p>Target: <b>{money(worked)}</b></p></>
      : <Field label="Target"><input required inputMode="decimal" value={f.amount} onChange={(e) => up({ amount: e.target.value })} /></Field>}
    <div className="two"><Field label="Measured by"><select value={f.basis} onChange={(e) => up({ basis: e.target.value })}><option value="investments">Investments</option><option value="net">Net worth</option></select></Field><Field label="By the end of" hint="Optional"><input type="number" min={new Date().getFullYear()} max="2200" placeholder="Year" value={f.year} onChange={(e) => up({ year: e.target.value })} /></Field></div>
    <label className="check"><input type="checkbox" checked={f.inflate} onChange={(e) => up({ inflate: e.target.checked })} /> The target is in today’s money, so it rises with inflation</label>
  </Form></Dialog>;
}

// ---- Progress against a plan ----
function Track({ data, cur, reload, dirty }: any) {
  const t = data.track, [err, setErr] = useState('');
  const track = (scenarioId: number | null) => api('/plan/track', 'PUT', { scenarioId }).then(() => { setErr(''); reload(); }, (e) => setErr(e.message));
  return <Card title="Progress against a plan">
    {!t && <><p className="muted">Keep a copy of this plan’s figures as they are today. As you update your balances, you’ll see whether you’re ahead or behind.</p><button disabled={dirty} onClick={() => track(cur.id)}>Track {cur.name}</button>{dirty && <p className="muted small">Save your changes first.</p>}</>}
    {t && <><p>Tracking <b>{t.name}</b> as it was on {day(t.date)}.</p>
      {t.planned ? t.date === data.now.date && !t.newAccounts ? <p className="muted">Started today. Come back after your next balance update.</p>
        : <table><thead><tr><th></th><th className="n">Planned</th><th className="n">Actual</th><th className="n">Difference</th></tr></thead><tbody>{(Object.keys(BASIS) as Basis[]).map((b) => { const d = data.now[b] - t.planned[b]; return <tr key={b}><td>{BASIS[b]}</td><td className="n">{money(t.planned[b])}</td><td className="n">{money(data.now[b])}</td><td className={`n ${d < 0 ? 'down' : 'up'}`}><b>{signed(d)}</b></td></tr>; })}</tbody></table>
        : <p className="muted">That plan has ended.</p>}
      {t.newAccounts > 0 && <Notice tone="warn">{t.newAccounts === 1 ? 'An account was' : `${t.newAccounts} accounts were`} added since then, which changes the comparison. Start again to include {t.newAccounts === 1 ? 'it' : 'them'}.</Notice>}
      <div className="row"><button disabled={dirty} onClick={() => track(cur.id)}>Start again with {cur.name}</button><button className="link" onClick={() => track(null)}>Stop tracking</button></div></>}
    {err && <Notice tone="bad">{err}</Notice>}
  </Card>;
}

// ---- Assumptions ----
const show = (x: number) => String(+(x * 100).toFixed(4));
/** Keeps what was typed while it isn't a number yet, and only passes on numbers in range. */
export function Num({ value, onChange, scale = 1, min = -Infinity, max = Infinity, blank, label, placeholder, whole, className, format }: { value: number | null | undefined; onChange: (n: number | null) => void; scale?: number; min?: number; max?: number; blank?: boolean; label: string; placeholder?: string; whole?: boolean; className?: string; format?: (text: string) => string }) {
  const text = value == null ? '' : String(+(value / scale).toFixed(6)), [s, setS] = useState(text), typed = useRef(text), [on, setOn] = useState(false);
  useEffect(() => { if (text !== typed.current) { typed.current = text; setS(text); } }, [text]);
  const read = (t: string) => { const c = t.replace(/[$,%\s]/g, ''); if (!c) return blank ? null : undefined; const n = Number(c); return !Number.isFinite(n) || n < min || n > max || (whole && !Number.isInteger(n)) ? undefined : n; };
  const bad = read(s) === undefined && !(on && !s);
  return <input className={className} aria-label={label} aria-invalid={bad || undefined} title={bad ? 'Not used until it’s a valid number' : undefined} inputMode="decimal" placeholder={placeholder} value={!on && !bad && s && format ? format(text) : s} onFocus={() => { setOn(true); if (s === '0') setS(''); }}
    onChange={(e) => { setS(e.target.value); const n = read(e.target.value); if (n === undefined) return; const v = n === null ? null : +(n * scale).toFixed(8); typed.current = v === null ? '' : String(+(v / scale).toFixed(6)); onChange(v); }}
    onBlur={() => { setOn(false); if (read(s) === undefined) { setS(text); typed.current = text; } }} />;
}
export const Percent = (p: any) => <Num {...p} scale={0.01} min={p.min ?? -95} max={p.max ?? 500} />;
export const Dollars = (p: any) => <Num {...p} scale={100} max={1e11} format={(t) => money(Number(t) * 100, !Number.isInteger(Number(t)))} />;
export const Year = (p: any) => <Num {...p} whole min={1900} max={2200} />;

const X = ({ what, go }: { what: string; go: () => void }) => <button type="button" className="icon" aria-label={`Remove ${what}`} onClick={go}>✕</button>;
const replace = (l: any[], i: number, p: object | null) => (p ? l.map((x, k) => (k === i ? { ...x, ...p } : x)) : l.filter((_, k) => k !== i));
const names = (l: string[]) => l.map((x) => x || 'Unnamed').join(', ');

function Editor({ data, plan, set }: any) {
  const y = +data.now.date.slice(0, 4), up = (p: object) => set({ ...plan, ...p }), [open, setOpen] = useState('');
  const fold = (id: string) => ({ open: open === id, onToggle: () => setOpen(open === id ? '' : id) });
  const own = (a: any) => plan.accounts[a.id] ?? {}, rate = (a: any) => own(a).growth ?? a.growth;
  const setAccounts = (list: any[], p: any) => { const accounts = clone(plan.accounts); for (const a of list) { const n = { ...accounts[a.id], ...p }; for (const k of Object.keys(n)) if (n[k] === null) delete n[k]; if (Object.keys(n).length) accounts[a.id] = n; else delete accounts[a.id]; } return accounts; };
  const acct = (a: any, p: any) => up({ accounts: setAccounts([a], p) });
  const debts = data.accounts.filter((a: any) => isDebt(a.kind)), assets = data.accounts.filter((a: any) => !isDebt(a.kind));

  // One growth rate for ordinary investments. Accounts can still differ, and then it says so.
  const main = assets.filter((a: any) => ['brokerage', 'retirement', 'hsa'].includes(a.kind)), rates = [...new Set<number>(main.map(rate))], growth = rates.length === 1 ? rates[0] : null;
  const setGrowth = (g: number) => up({ accounts: setAccounts(main, { growth: g }), ...(plan.transferGrowth === growth && { transferGrowth: g }) });
  const added = assets.filter((a: any) => own(a).yearly !== undefined), paid = debts.filter((a: any) => own(a).yearly);
  const sum = (l: any[]) => l.reduce((s, a) => s + own(a).yearly, 0), adding = added.filter((a: any) => own(a).yearly);
  const usesTransfer = plan.holdings.some((h: any) => h.sales.length) || plan.events.some((e: any) => e.cents > 0);
  const free = data.holdings.filter((h: any) => !plan.holdings.some((r: any) => r.key === h.key));
  const total = plan.events.reduce((s: number, e: any) => s + e.cents, 0), spend = plan.spending, setSpend = (p: object) => up({ spending: { ...spend, ...p } });

  return <Card title="What this plan assumes">
    <Fold label="Investments grow" {...fold('growth')} value={growth === null ? (main.length ? 'Varies' : null) : `${show(growth)}%`}
      note={[`A year${plan.holdings.length ? ', except the ones listed below' : ''}`, usesTransfer && plan.transferGrowth !== growth && `money from sales ${show(plan.transferGrowth)}%`].filter(Boolean).join('; ')}>
      <div className="fields">{main.length > 0 && <label><span>Growth a year (%)</span><Percent label="Growth of investments" blank placeholder="Varies" value={growth} onChange={(g: number | null) => g !== null && setGrowth(g)} /></label>}
        {usesTransfer && <label><span>Money from sales grows (%)</span><Percent label="Growth of money from sales" value={plan.transferGrowth} onChange={(transferGrowth: number) => up({ transferGrowth })} /></label>}</div>
      <details><summary>Set it by account</summary><div className="scroll"><table className="edit"><thead><tr><th>Account</th><th className="n">Today</th><th>Growth a year (%)</th></tr></thead><tbody>
        {assets.map((a: any) => <tr key={a.id}><td>{a.name}{a.cents === null && <small className="muted block">No balance yet, so it isn’t counted</small>}</td><td className="n">{money(a.cents)}</td><td><Percent blank label={`Growth of ${a.name}`} placeholder={show(a.growth)} value={own(a).growth} onChange={(g: number | null) => acct(a, { growth: g })} /></td></tr>)}</tbody></table></div>
        <p className="muted small">Grey numbers are the usual guess for that kind of account.</p></details>
    </Fold>

    {plan.holdings.map((h: any, i: number) => { const d = data.holdings.find((x: any) => x.key === h.key); return <Holding key={h.key} h={h} d={d} y={y} fold={fold(h.key)} set={(p: object) => up({ holdings: replace(plan.holdings, i, p) })} remove={() => up({ holdings: replace(plan.holdings, i, null) })} />; })}

    <Fold label="Added each year" {...fold('adds')} value={money(sum(added))} note={adding.length ? `${names(adding.map((a: any) => a.name))}${plan.saveUntil ? `, until ${plan.saveUntil}` : ''}` : 'Nothing yet'}>
      <ul className="items">{added.map((a: any) => <li key={a.id}><span className="name">{a.name}</span><Dollars label={`Added each year to ${a.name}`} min={-1e11} value={own(a).yearly} onChange={(yearly: number) => acct(a, { yearly })} /><X what={`what you add to ${a.name}`} go={() => acct(a, { yearly: null })} /></li>)}</ul>
      {added.length < assets.length && <p><select aria-label="Add an account" value="" onChange={(e) => acct(assets.find((a: any) => a.id === +e.target.value), { yearly: 0 })}><option value="">Add an account…</option>{assets.filter((a: any) => !added.includes(a)).map((a: any) => <option key={a.id} value={a.id}>{a.name}</option>)}</select></p>}
      <div className="fields"><label><span>Last year you add</span><Year blank label="Last year you add" placeholder="No end" value={plan.saveUntil} onChange={(saveUntil: number | null) => up({ saveUntil })} /></label><label><span>Goes up each year (%)</span><Percent label="How much more you add each year" min={-50} max={50} value={plan.raise} onChange={(raise: number) => up({ raise })} /></label></div>
    </Fold>

    {debts.length > 0 && <Fold label="Paid on debts each year" {...fold('debts')} value={money(sum(paid))} note={paid.length ? names(paid.map((a: any) => a.name)) : 'Debts stay the same until you enter payments'}>
      <div className="scroll"><table className="edit"><thead><tr><th>Debt</th><th className="n">Owed today</th><th>Interest rate (%)</th><th>Paid a year ($)</th></tr></thead><tbody>
        {debts.map((a: any) => <tr key={a.id}><td>{a.name}</td><td className="n">{money(a.cents === null ? null : -a.cents)}</td><td><Percent blank label={`Interest rate on ${a.name}`} placeholder="0" value={own(a).growth} onChange={(g: number | null) => acct(a, { growth: g })} /></td><td><Dollars blank label={`Paid each year on ${a.name}`} placeholder="0" min={0} value={own(a).yearly} onChange={(yearly: number | null) => acct(a, { yearly })} /></td></tr>)}</tbody></table></div>
      <p className="muted small">Payments cover interest first.</p></Fold>}

    {plan.events.length > 0 && <Fold label="Costs and windfalls" {...fold('events')} value={`${total > 0 ? '+' : ''}${money(total)}`} note={plan.events.map((e: any) => `${e.label || 'Unnamed'} ${e.year}`).join(', ')}>
      <ul className="items events">{plan.events.map((e: any, i: number) => <OneTime key={i} e={e} projects={data.projects} set={(p: object | null) => up({ events: replace(plan.events, i, p) })} />)}</ul>
      <button type="button" className="link" onClick={() => up({ events: [...plan.events, { year: y + 1, label: '', cents: 0 }] })}>+ Add a cost or windfall</button></Fold>}

    {plan.drop && <Fold label="Market drop" {...fold('drop')} value={`−${show(plan.drop.pct)}%`} note={`In ${plan.drop.year}`}>
      <div className="fields"><label><span>Year</span><Year label="Year of the drop" value={plan.drop.year} onChange={(year: number) => up({ drop: { ...plan.drop, year } })} /></label><label><span>Investments fall by (%)</span><Percent label="Size of the drop" min={0} max={95} value={plan.drop.pct} onChange={(p: number) => up({ drop: { ...plan.drop, pct: p } })} /></label></div>
      <button type="button" className="link" onClick={() => up({ drop: null })}>Remove</button></Fold>}

    {spend && <Fold label="Retirement spending" {...fold('spending')} value={`${money(spend.yearly / 12)} a month`} note={`From ${spend.from}${spend.linked ? ', as on the Retirement page' : ''}`}>
      {spend.linked ? <p>This follows your age, monthly spending and tax on the <a href="#/retirement">Retirement page</a>. One-time costs there aren’t included.</p>
        : <div className="fields"><label><span>From year</span><Year label="Spend from year" value={spend.from} onChange={(from: number) => setSpend({ from })} /></label><label><span>Spending a month ($)</span><Num label="Spending a month" scale={100 / 12} min={0} max={1e10} value={spend.yearly} onChange={(n) => setSpend({ yearly: Math.round(n!) })} /></label><label><span>Tax on withdrawals (%)</span><Percent label="Tax on withdrawals" min={0} max={95} value={spend.tax} onChange={(tax: number) => setSpend({ tax })} /></label></div>}
      <p className="muted small">In today’s money, taken evenly from cash and investments, and rising with inflation.{plan.saveUntil === null || plan.saveUntil >= spend.from ? ' You also keep adding money, unless you set the last year you add.' : ''}</p>
      <div className="row">{spend.linked ? <button type="button" className="link" onClick={() => { const { linked, ...last } = spend; up({ spending: last }); }}>Use other figures</button> : data.retirement && <button type="button" className="link" onClick={() => up({ spending: data.retirement })}>Use the Retirement page’s figures</button>}<button type="button" className="link" onClick={() => up({ spending: null })}>Remove</button></div></Fold>}

    <Fold label="Assumptions" {...fold('rest')} note={`${show(plan.inflation)}% inflation, ${show(plan.withdrawal)}% withdrawn a year, shown through ${plan.endYear}`}>
      <div className="fields"><label><span>Inflation (%)</span><Percent label="Inflation" min={-5} max={50} value={plan.inflation} onChange={(inflation: number) => up({ inflation })} /></label><label><span>Withdrawal rate (%)</span><Percent label="Withdrawal rate" min={0.1} max={50} value={plan.withdrawal} onChange={(withdrawal: number) => up({ withdrawal })} /></label><label><span>Show through</span><Year label="Show through" value={plan.endYear} onChange={(endYear: number) => up({ endYear })} /></label></div>
      <p className="muted small">Every plan and the Retirement page use the same inflation and withdrawal rate, so saving a change here changes them all.</p></Fold>

    <div className="row more"><span className="muted small">Add to this plan</span>
      {free.length > 0 && <select aria-label="Add a stock or coin with its own path" value="" onChange={(e) => { up({ holdings: [...plan.holdings, { key: e.target.value, growth: 0.07, changes: [], sales: [], tax: 0.15 }] }); setOpen(e.target.value); }}><option value="">Stock or coin…</option>{free.map((h: any) => <option key={h.key} value={h.key}>{h.label} ({money(h.cents)})</option>)}</select>}
      <button type="button" onClick={() => { up({ events: [...plan.events, { year: y + 1, label: '', cents: 0 }] }); setOpen('events'); }}>Cost or windfall</button>
      {!plan.drop && <button type="button" onClick={() => { up({ drop: { year: y + 2, pct: 0.35 } }); setOpen('drop'); }}>Market drop</button>}
      {!spend && <button type="button" onClick={() => { up({ spending: data.retirement ?? { from: Math.max(y + 1, plan.saveUntil ? plan.saveUntil + 1 : y + 10), yearly: 6000000, tax: 0.15 } }); setOpen('spending'); }}>Retirement spending</button>}</div>
  </Card>;
}

/** A stock or coin with its own growth, price changes and sales. */
function Holding({ h, d, y, fold, set, remove }: any) {
  const name = d?.label ?? h.key.slice(2);
  const says = [...h.changes.map((c: any) => `${c.price !== null ? `${price(c.price)} in ${c.year}, then ${show(c.growth)}%` : `Then ${show(c.growth)}% from ${c.year}`}`),
    ...h.sales.map((s: any) => `Sell ${s.unit === 'shares' ? `${qty(s.amount)} shares` : money(s.amount)} a year, ${s.to ? `${s.from} to ${s.to}` : `from ${s.from}`}`)];
  return <Fold label={name} {...fold} value={`${show(h.growth)}%`} note={d ? says.join('. ') || 'No sales' : 'You don’t hold this now, so it has no effect'}>
    {d && <p className="muted small">{qty(d.quantity)} worth {money(d.cents)}, {price(d.cents / d.quantity / 100)} each.</p>}
    <div className="fields"><label><span>Growth a year (%)</span><Percent label={`Growth of ${name}`} value={h.growth} onChange={(growth: number) => set({ growth })} /></label>
      {h.sales.length > 0 && <label><span>Tax (% of the sale)</span><Percent label={`Tax on sales of ${name}`} min={0} max={95} value={h.tax} onChange={(tax: number) => set({ tax })} /></label>}</div>
    {h.changes.map((c: any, k: number) => { const ch = (p: object | null) => set({ changes: replace(h.changes, k, p) }); return <div key={k} className="fields">
      <label><span>From</span><Year className="short" label="Change from year" value={c.year} onChange={(year: number) => ch({ year })} /></label><label><span>Growth becomes (%)</span><Percent label="New growth" value={c.growth} onChange={(growth: number) => ch({ growth })} /></label>
      <label><span>Price that year ($)</span><Num blank label="Price at the end of that year" placeholder="Optional" min={0} max={1e9} value={c.price} onChange={(p) => ch({ price: p })} /></label><X what="this change" go={() => ch(null)} /></div>; })}
    {h.sales.map((s: any, k: number) => { const A = s.unit === 'shares' ? Num : Dollars, ch = (p: object | null) => set({ sales: replace(h.sales, k, p) }); return <div key={k} className="fields">
      <label><span>Sell each year</span><A className="short" label="Amount to sell each year" min={0} value={s.amount} onChange={(amount: any) => ch({ amount })} /></label>
      <label><span>In</span><select aria-label="Sell in" value={s.unit} onChange={(e) => { const p = d ? d.cents / d.quantity : 100, toShares = e.target.value === 'shares', c = (n: number) => Math.round(toShares ? n / p : n * p); ch({ unit: e.target.value, amount: c(s.amount), increase: c(s.increase) }); }}><option value="shares">Shares</option><option value="dollars">Dollars</option></select></label>
      <label><span>From</span><Year className="short" label="First year of sales" value={s.from} onChange={(from: number) => ch({ from })} /></label><label><span>Until</span><Year className="short" blank label="Last year of sales" placeholder="No end" value={s.to} onChange={(to: number | null) => ch({ to })} /></label>
      <label><span>More each year</span><A className="short" label="Sell this much more each year" value={s.increase} onChange={(increase: any) => ch({ increase })} /></label><X what="these sales" go={() => ch(null)} /></div>; })}
    <div className="row"><button type="button" className="link" onClick={() => set({ sales: [...h.sales, { from: y + 1, to: null, unit: 'shares', amount: d ? Math.max(1, Math.round(d.quantity / 20)) : 1, increase: 0 }] })}>+ Sell some each year</button><button type="button" className="link" onClick={() => set({ changes: [...h.changes, { year: y + 5, growth: h.growth, price: null }] })}>+ Change growth later</button><button type="button" className="link" onClick={remove}>Remove its own path</button></div>
  </Fold>;
}

/** The amount is typed without a sign: whether it comes in or goes out is a choice of its own. */
function OneTime({ e, projects, set }: any) {
  const [gain, setGain] = useState(e.cents > 0), flip = (g: boolean) => { setGain(g); set({ cents: g ? Math.abs(e.cents) : 0 - Math.abs(e.cents) }); };
  useEffect(() => { if (e.cents) setGain(e.cents > 0); }, [e.cents]);
  return <li><Year className="year" label="Year" value={e.year} onChange={(year: number) => set({ year })} />
    {e.projectId ? <><span className="linked">{e.label}<small className="muted block">From <a href="#/projects">Projects</a></small></span><span>{money(-e.cents)}</span><button type="button" className="link" onClick={() => set({ projectId: undefined })}>Unlink</button></>
      : <><select aria-label="Cost or windfall" value={gain ? 'in' : 'out'} onChange={(x) => flip(x.target.value === 'in')}><option value="out">Cost</option><option value="in">Windfall</option></select><input className="name" aria-label="What for" placeholder="What for" maxLength={200} value={e.label} onChange={(x) => set({ label: x.target.value })} />
        <Dollars label="Amount" min={0} value={Math.abs(e.cents)} onChange={(c: number) => set({ cents: gain ? c : 0 - c })} />
        {projects.some((p: any) => !p.done) && <select aria-label="Use a project" value="" onChange={(x) => { const p = projects.find((q: any) => q.id === +x.target.value); set({ projectId: p.id, label: p.name, cents: 0 - p.cents }); }}><option value="">Use a project…</option>{projects.filter((p: any) => !p.done).map((p: any) => <option key={p.id} value={p.id}>{p.name}</option>)}</select>}</>}
    <X what={e.label || 'this amount'} go={() => set(null)} /></li>;
}

// ---- Year by year ----
function YearTable({ data, rows, real, age, rate }: any) {
  const keys = rows[0].holdings.map((h: any) => h.key), [pick, setPick] = useState(''), key = keys.includes(pick) ? pick : keys[0];
  const name = (k: string) => data.holdings.find((h: any) => h.key === k)?.label ?? k.slice(2), m = (c: number, r: any) => money(real ? c / r.inflation : c);
  const transfer = rows.some((r: any) => r.transfer > 0), spent = rows.some((r: any) => r.spent > 0);
  return <Card title="Year by year" action={keys.length > 1 && <label>Sales of <select value={key} onChange={(e) => setPick(e.target.value)}>{keys.map((k: string) => <option key={k} value={k}>{name(k)}</option>)}</select></label>}>
    <p className="muted small">{real ? 'In today’s money.' : 'In each year’s own money.'} Figures are for the end of the year.</p>
    <div className="scroll tall"><table className="years"><thead><tr><th>Year</th><th className="n">Net worth</th><th className="n">Investments</th><th className="n">Debts</th><th className="n">{pct(rate, (rate * 100) % 1 ? 1 : 0)} a month</th>{spent && <th className="n">Withdrawn</th>}
      {key && <><th className="n">{name(key)} price</th><th className="n">Sold</th><th className="n">Sale</th><th className="n">Tax</th><th className="n">Left</th><th className="n">Worth</th></>}{transfer && <th className="n">Transfer account</th>}</tr></thead>
      <tbody>{rows.map((r: any, i: number) => { const h = r.holdings.find((x: any) => x.key === key); return <tr key={r.date}><td className="nowrap"><b>{i ? r.year : 'Today'}</b>{age(r.year) && <small className="muted"> {age(r.year)}</small>}</td><td className="n">{m(r.net, r)}</td><td className="n">{m(r.investments, r)}</td><td className="n">{m(-r.debts, r)}</td><td className="n">{m(r.income / 12, r)}</td>{spent && <td className="n">{r.spent ? m(r.spent, r) : ''}</td>}
        {key && <><td className="n">{h && price(real ? h.price / r.inflation : h.price)}</td><td className="n">{h?.sold ? qty(+h.sold.toFixed(2)) : ''}</td><td className="n">{h?.gross ? m(h.gross, r) : ''}</td><td className="n">{h?.tax ? m(h.tax, r) : ''}</td><td className="n">{h && qty(+h.shares.toFixed(2))}</td><td className="n">{h && m(h.cents, r)}</td></>}{transfer && <td className="n">{m(r.transfer, r)}</td>}</tr>; })}</tbody></table></div>
  </Card>;
}
