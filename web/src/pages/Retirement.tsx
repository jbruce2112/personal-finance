import { useEffect, useRef, useState } from 'react';
import { PlanChart, SplitBar } from '../charts';
import { api, money, pct, useApi } from '../lib';
import { Card, Field, Fold, Form, LoadError, Notice } from '../ui';
import { Dollars, Num, Percent } from './Plan';

type Msg = { tone: 'good' | 'bad'; text: string } | null;
const short = (x: number) => pct(x, (+(x * 100).toFixed(4)) % 1 ? 2 : 0);

export function RetirementPage() {
  const [plan, setPlan] = useState<number | null>(null), { data, error, reload } = useApi(`/retirement${plan === null ? '' : `?planId=${plan}`}`), [msg, setMsg] = useState<Msg>(null);
  if (error) return <LoadError error={error} retry={reload} />;
  if (!data) return null;
  if (data.birthYear === null) return <Birth done={reload} />;
  const load = async (f: File) => {
    try {
      let b;
      try { b = JSON.parse(await f.text()); } catch { b = null; }
      if (!b?.retirement) throw new Error('That isn’t a retirement file.');
      await api('/retirement', 'PUT', { input: b.retirement });
      reload();
      setMsg({ tone: 'good', text: 'Retirement figures loaded.' });
    } catch (e) { setMsg({ tone: 'bad', text: (e as Error).message }); }
  };
  return <>{msg && <Notice tone={msg.tone}>{msg.text}</Notice>}<Calculator data={data} pickPlan={setPlan} load={load} reload={reload} /></>;
}

function Birth({ done }: { done: () => void }) {
  const [born, setBorn] = useState('');
  return <Card title="When can you retire?"><p className="muted">This page works in ages, so it needs the year you were born. You can change it in Settings.</p>
    <Form submit="Continue" onSubmit={async () => { await api('/settings', 'PUT', { birthYear: Number(born) }); done(); }}><Field label="Year you were born"><input type="number" required min={1900} max={new Date().getFullYear()} value={born} onChange={(e) => setBorn(e.target.value)} /></Field></Form></Card>;
}

/** Named amounts that add up, such as monthly spending. */
function Lines({ items, set, add, max }: { items: any[]; set: (l: any[]) => void; add: string; max?: number }) {
  const put = (i: number, p: object) => set(items.map((x, k) => (k === i ? { ...x, ...p } : x)));
  return <><ul className="items">{items.map((l, i) => <li key={i}><input className="name" aria-label="Name" placeholder="What for" maxLength={100} value={l.name} onChange={(e) => put(i, { name: e.target.value })} /><Dollars label={`Amount for ${l.name || 'this line'}`} min={0} value={l.cents} onChange={(cents: number) => put(i, { cents })} />
    {l.loan ? <span className="gap" /> : <button type="button" className="icon" aria-label={`Remove ${l.name || 'this line'}`} onClick={() => set(items.filter((_, k) => k !== i))}>✕</button>}</li>)}</ul>
    <button type="button" className="link" disabled={items.length >= (max ?? 100)} onClick={() => set([...items, { name: '', cents: 0 }])}>+ {add}</button></>;
}
const named = (l: any[]) => l.filter((x) => x.cents).map((x) => x.name || 'Unnamed').join(', ');

function Calculator({ data, pickPlan, load, reload }: any) {
  const [draft, setDraft] = useState<any>(data.input), [live, setLive] = useState<any>(null), [err, setErr] = useState(''), [busy, setBusy] = useState(false), file = useRef<HTMLInputElement>(null);
  const [open, setOpen] = useState(data.started ? '' : 'spend'), fold = (id: string) => ({ open: open === id, onToggle: () => setOpen(open === id ? '' : id) });
  const savedKey = JSON.stringify(data.input), dirty = JSON.stringify(draft) !== savedKey;
  // Saved figures come back as the new starting point.
  useEffect(() => { setDraft(data.input); }, [savedKey]);
  useEffect(() => {
    if (!dirty) { setLive(null); setErr(''); return; }
    let on = true;
    const t = setTimeout(() => api('/retirement/try', 'POST', { input: draft, planId: data.planId }).then((r) => { if (on) { setLive(r); setErr(''); } }, (e) => on && setErr(e.message)), 200);
    return () => { on = false; clearTimeout(t); };
  }, [draft, dirty, data.planId]);
  const save = async () => { setBusy(true); setErr(''); try { await api('/retirement', 'PUT', { input: draft }); reload(); } catch (e) { setErr((e as Error).message); } finally { setBusy(false); } };

  const r = (live ?? data).result, n = r.need, p = r.pay, d = draft, up = (x: object) => setDraft({ ...d, ...x });
  const rate = (k: string, label: string, min: number, max: number) => <label><span>{label} (%)</span><Percent label={label} min={min} max={max} value={d[k]} onChange={(v: number) => up({ [k]: v })} /></label>;
  const when = (a: number | null, last = 100) => (a === null ? `Not by ${last}` : a <= r.age ? 'Now' : `Age ${a}`);
  // What was typed adds up here at once, before the server has answered.
  const monthly = d.spend.reduce((s: number, l: any) => s + (d.payoff && l.loan ? 0 : l.cents), 0), owed = d.payoff ? d.owed ?? data.mortgage : 0, costs = d.costs.reduce((s: number, l: any) => s + l.cents, 0) + owed;
  const empty = n.annual <= 0, hasLoan = d.spend.some((l: any) => l.loan), years = d.age - r.age;
  // The line stops well above the goal, so that a long, fast climb doesn't flatten it.
  const top = 1.5 * Math.max(n.goal, r.atTarget), over = empty ? -1 : r.points.findIndex((x: any) => x.cents > top), mine = over < 0 ? r.points : r.points.slice(0, Math.max(2, over));

  return (
    <>
      <Card>
        <div className="hero"><div><span className="muted">{empty ? 'Start with what you’ll spend' : `At ${short(d.growth)} a year, you reach your goal`}</span>
          <h1>{empty ? 'When can you retire?' : r.goalAge === null ? 'Not by age 100' : r.goalAge <= r.age ? 'Already' : `At age ${r.goalAge}`}</h1></div>
          <dl className="stats"><div><dt>Saved today</dt><dd>{money(data.investments)}</dd></div>{!empty && <div><dt>Retirement goal</dt><dd>{money(n.goal)}</dd></div>}{!empty && r.progress !== null && <div><dt>Progress</dt><dd>{pct(r.progress)}</dd></div>}</dl></div>
        {!empty && <Notice tone={r.surplus >= 0 ? 'good' : 'warn'}>At {r.target} you’d have {money(r.atTarget)}. {r.surplus >= 0 ? `That covers your goal, with ${money(r.surplus)} to spare.` : `That’s ${money(-r.surplus)} short of your goal.`}</Notice>}
        {data.plans.length > 0 && <div className="row controls"><label>Compare with <select value={data.planId} disabled={dirty} title={dirty ? 'Save or discard your changes first' : undefined} onChange={(e) => pickPlan(+e.target.value)}><option value={0}>Nothing</option>{data.plans.map((x: any) => <option key={x.id} value={x.id}>{x.name}</option>)}</select></label></div>}
        <PlanChart history={{ label: '', color: 'var(--text)', points: [] }} goals={empty ? [] : [{ label: 'Goal', color: 'var(--muted)', points: r.points.map((x: any) => ({ date: x.date, v: n.goal })) }]} note={(x) => `age ${+x.slice(0, 4) - data.birthYear}`}
          lines={[{ label: `This page, at ${short(d.growth)} a year`, color: 'var(--c1)', points: mine.map((x: any) => ({ date: x.date, v: x.cents })) }, ...(r.plan ? [{ label: `${r.plan.name}, from the Plan page`, color: 'var(--c2)', points: r.plan.points.map((x: any) => ({ date: x.date, v: x.cents })) }] : [])]} />
        <p className="muted small">Everything is in today’s money. An estimate, not a forecast: it assumes the same return every year.</p>
      </Card>

      <Card title="Your retirement">
        <Fold label="Retire at" {...fold('age')} value={`Age ${d.age}`} note={years > 0 ? `${years} ${years === 1 ? 'year' : 'years'} from now` : 'Now'}>
          <div className="fields"><label><span>Retirement age</span><Num label="Retirement age" whole min={18} max={100} value={d.age} onChange={(age) => up({ age })} /></label></div></Fold>
        <Fold label="Monthly spending" {...fold('spend')} value={money(monthly)} note={named(d.payoff ? d.spend.filter((l: any) => !l.loan) : d.spend) || 'What you’ll spend once you’ve retired'}>
          <Lines items={d.spend} set={(spend) => up({ spend })} add="Add a monthly cost" />
          {hasLoan && <p><label className="check"><input type="checkbox" checked={d.payoff} onChange={(e) => up({ payoff: e.target.checked })} /><span>Pay off the house when I retire<small className="muted block">Drops the loan payment and adds what you still owe to the one-time costs</small></span></label></p>}</Fold>
        <Fold label="One-time costs" {...fold('costs')} value={money(costs)} note={[named(d.costs), d.payoff && 'the house'].filter(Boolean).join(', ') || 'None'}>
          <Lines items={d.costs} set={(costs) => up({ costs })} add="Add a one-time cost" />
          {d.payoff && <div className="fields"><label><span>Owed on the house then</span><Dollars label="Owed on the house then" blank min={0} placeholder={money(data.mortgage)} value={d.owed} onChange={(owed: number | null) => up({ owed })} /></label><small className="muted">{data.mortgage > 0 ? 'Blank uses today’s mortgage balance.' : 'You have no mortgage account to read this from.'}</small></div>}</Fold>
        <Fold label="Saving each year" {...fold('saving')} value={money(d.saving)} note="Until you retire">
          <div className="fields"><label><span>Saved each year</span><Dollars label="Saved each year" min={0} value={d.saving} onChange={(saving: number) => up({ saving })} /></label></div>
          <details><summary>Work it out from my pay</summary><Pay d={d} p={p} lim={data.limits} up={up} /></details></Fold>
        <Fold label="Investments grow" {...fold('growth')} value={short(d.growth)} note="A year, before inflation"><div className="fields">{rate('growth', 'Growth a year', -50, 500)}</div></Fold>
        <Fold label="Assumptions" {...fold('rest')} note={`${short(d.tax)} tax, ${short(d.withdrawal)} withdrawn a year, ${short(d.inflation)} inflation`}>
          <div className="fields">{rate('tax', 'Tax on withdrawals', 0, 95)}{rate('withdrawal', 'Withdrawal rate', 0.1, 50)}{rate('inflation', 'Inflation', -5, 50)}</div>
          <p className="muted small">Every plan on the Plan page uses the same withdrawal rate and inflation, so saving a change here changes them all.</p></Fold>
        {!empty && <p className="more small muted">{money(n.annual)} a year is {money(n.gross)} before tax. At {short(d.withdrawal)} withdrawn a year, that takes {money(n.pot)}{n.goal > n.pot ? `, and one-time costs make it ${money(n.goal)}` : ''}.</p>}
      </Card>

      {!empty && <Card title="How much depends on the return"><p className="muted">The same savings and goal, with only the return changed.</p><div className="scroll"><table><thead><tr><th>Yearly return</th><th className="n">Saved at {r.target}</th><th className="n">Reach your goal</th></tr></thead><tbody>
        {r.rates.map((x: any) => <tr key={x.growth} className={x.growth === d.growth ? 'pick' : ''}><th scope="row">{short(x.growth)}</th><td className="n">{money(x.cents)}</td><td className="n">{when(x.reached)}</td></tr>)}
        {r.plan && <tr><th scope="row">{r.plan.name}</th><td className="n">{r.plan.cents === null ? `Ends at ${r.plan.lastAge}` : money(r.plan.cents)}</td><td className="n">{when(r.plan.reached, r.plan.lastAge)}</td></tr>}</tbody></table></div></Card>}

      {!empty && data.investments > 0 && <Card title="Getting to 59½"><p>{r.bridge.years === 0 ? 'You’d be past 59½ at your target age, so your retirement accounts are open to you without a penalty.' : `Retiring at ${r.target} leaves ${r.bridge.years} years before a 401k opens without a penalty. That takes about ${money(r.bridge.need)}${n.goal > n.pot ? ', with your one-time costs' : ''}. If today’s split holds, your other investments would have about ${money(r.bridge.have)} by then, so ${r.bridge.have >= r.bridge.need ? 'it’s covered' : `you’d be ${money(r.bridge.need - r.bridge.have)} short`}.`}</p>
        <SplitBar parts={[{ label: 'Brokerage and crypto, open at any age', cents: data.open, color: 'var(--c1)' }, { label: 'Retirement accounts and HSA', cents: data.investments - data.open, color: 'var(--c2)' }]} /></Card>}

      <Card title="Your figures"><div className="row"><a className="button" href="/api/retirement/export" download>Save to a file</a><button disabled={dirty} onClick={() => file.current?.click()}>Load a retirement file</button><input ref={file} type="file" hidden accept=".json,application/json" onChange={(e) => { const f = e.target.files?.[0]; if (f) load(f); e.target.value = ''; }} /></div></Card>

      {err && <Notice tone="bad">{err}</Notice>}
      {dirty && <div className="commit"><span className="muted">Nothing is kept until you save.</span><button disabled={busy} onClick={() => setDraft(data.input)}>Discard</button><button className="primary" disabled={busy || !!err} onClick={save}>Save</button></div>}
    </>
  );
}

function Pay({ d, p, lim, up }: any) {
  const pay = (x: object) => up({ pay: { ...d.pay, ...x } });
  const amount = (k: string, label: string) => <label><span>{label}</span><Dollars label={label} min={0} value={d.pay[k]} onChange={(v: number) => pay({ [k]: v })} /></label>;
  const rate = (k: string, label: string, max = 100) => <label><span>{label} (%)</span><Percent label={label} min={0} max={max} value={d.pay[k]} onChange={(v: number) => pay({ [k]: v })} /></label>;
  return <><div className="fields">{amount('salary', 'Salary')}{rate('bonus', 'Bonus', 1000)}{rate('plan', '401k')}{rate('planBonus', '401k from bonus')}{amount('hsa', 'HSA')}{amount('ira', 'IRA')}{amount('other', 'Other investments')}{rate('goal', 'Goal, of gross income')}</div>
    <p>Total saved: <b>{money(p.saved)}</b>{p.share !== null && `, ${pct(p.share, 1)} of your gross income. That’s ${money(Math.abs(p.saved - p.goal))} ${p.saved >= p.goal ? 'over' : 'short of'} your goal of ${money(p.goal)}`}.</p>
    <p className="muted small">401k total: {money(p.plan)}{p.plan > lim.plan ? `, which is ${money(p.plan - lim.plan)} over the limit` : ''}. {lim.year} limits: {money(lim.plan)} for a 401k, {money(lim.ira)} for an IRA, and {money(lim.hsaSelf)} for an HSA or {money(lim.hsaFamily)} for a family.</p>
    {p.saved > 0 && p.saved !== d.saving && <button type="button" onClick={() => up({ saving: p.saved })}>Use {money(p.saved)} a year</button>}</>;
}
