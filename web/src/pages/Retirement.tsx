import { useEffect, useRef, useState, type ReactNode } from 'react';
import { PlanChart, SplitBar } from '../charts';
import { api, money, pct, useApi } from '../lib';
import { Card, Field, Form, LoadError, Notice } from '../ui';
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

const Row = ({ label, note, children }: { label: string; note?: ReactNode; children: ReactNode }) => <label><span>{label}{note && <small className="muted">{note}</small>}</span>{children}</label>;
const Out = ({ label, note, strong, children }: { label: string; note?: ReactNode; strong?: boolean; children: ReactNode }) => <div><span>{strong ? <b>{label}</b> : label}{note && <small className="muted">{note}</small>}</span>{strong ? <b>{children}</b> : <span className="v">{children}</span>}</div>;
const Yes = ({ ok }: { ok: boolean }) => <span className={ok ? 'up' : 'down'}><span aria-hidden="true">{ok ? '👍' : '👎'}</span> {ok ? 'Yes' : 'No'}</span>;

function Calculator({ data, pickPlan, load, reload }: any) {
  const [draft, setDraft] = useState<any>(data.input), [live, setLive] = useState<any>(null), [err, setErr] = useState(''), [busy, setBusy] = useState(false), file = useRef<HTMLInputElement>(null);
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

  const r = (live ?? data).result, n = r.need, p = r.pay, lim = data.limits, d = draft;
  const up = (x: object) => setDraft({ ...d, ...x }), pay = (x: object) => up({ pay: { ...d.pay, ...x } });
  const $ = (k: string, label: string, note?: ReactNode) => <Row label={label} note={note}><Dollars label={label} min={0} value={d[k]} onChange={(v: number) => up({ [k]: v })} /></Row>;
  const rate = (k: string, label: string, min: number, max: number) => <Row label={`${label} (%)`}><Percent label={label} min={min} max={max} value={d[k]} onChange={(v: number) => up({ [k]: v })} /></Row>;
  const age = (k: string, label: string) => <Row label={label}><Num label={label} whole min={18} max={100} value={d[k]} onChange={(v) => up({ [k]: v })} /></Row>;
  const pay$ = (k: string, label: string, note?: string) => <Row label={label} note={note}><Dollars label={label} min={0} value={d.pay[k]} onChange={(v: number) => pay({ [k]: v })} /></Row>;
  const payRate = (k: string, label: string, max = 100) => <Row label={`${label} (%)`}><Percent label={label} min={0} max={max} value={d.pay[k]} onChange={(v: number) => pay({ [k]: v })} /></Row>;
  const when = (a: number | null, last = 100) => (a === null ? `Not by ${last}` : a <= r.age ? 'Now' : `Age ${a}`);
  const empty = n.annual <= 0, goal = (label: string, cents: number) => ({ label, color: 'var(--muted)', points: r.points.map((x: any) => ({ date: x.date, v: cents })) });
  // The line stops well above the goals, so that a long, fast climb doesn't flatten them.
  const top = 1.5 * Math.max(n.full, r.atFull), over = empty ? -1 : r.points.findIndex((x: any) => x.cents > top), mine = over < 0 ? r.points : r.points.slice(0, Math.max(2, over));
  const steps = [...r.rates].reverse(), both = r.surplusBasic >= 0 && r.surplusFull >= 0;

  return (
    <>
      <Card>
        <div className="hero"><div><span className="muted">{empty ? 'Start with what you’ll spend' : `At ${short(d.growth)} a year, you reach your full goal`}</span>
          <h1>{empty ? 'When can you retire?' : r.fullAge === null ? 'Not by age 100' : r.fullAge <= r.age ? 'Already' : `At age ${r.fullAge}`}</h1>
          {!empty && <span>Basic goal: {when(r.basicAge).toLowerCase()}. Your target is age {r.target}.</span>}</div>
          <dl className="stats"><div><dt>Saved today</dt><dd>{money(data.investments)}</dd></div><div><dt>Full goal</dt><dd>{money(n.full)}</dd></div>{r.progress !== null && <div><dt>Progress</dt><dd>{pct(r.progress)}</dd></div>}</dl></div>
        {!empty && <Notice tone={both ? 'good' : 'warn'}>{both ? `At ${r.target} you’d have ${money(r.atFull)}. That covers both goals, with ${money(r.surplusFull)} to spare.`
          : r.surplusBasic >= 0 ? `At ${r.target} you’d have ${money(r.atFull)}. That covers the basic goal, but is ${money(-r.surplusFull)} short of the full one.`
          : `${r.target === d.partialAge ? `At ${r.target}` : `At ${d.partialAge}, when partial retirement starts,`} you’d be ${money(-r.surplusBasic)} short of the basic goal.`}</Notice>}
        <div className="row controls"><label className="saving">Saving a year <Dollars label="Saving a year" min={0} value={d.saving} onChange={(saving: number) => up({ saving })} /></label>
          <div className="row"><span id="return">Yearly return</span><div className="seg" role="group" aria-labelledby="return">{steps.map((x: any) => <button key={x.growth} aria-pressed={x.growth === d.growth} onClick={() => up({ growth: x.growth })}>{short(x.growth)}</button>)}</div></div>
          {data.plans.length > 0 && <label>Compare with <select value={data.planId} disabled={dirty} title={dirty ? 'Save or discard your changes first' : undefined} onChange={(e) => pickPlan(+e.target.value)}><option value={0}>Nothing</option>{data.plans.map((x: any) => <option key={x.id} value={x.id}>{x.name}</option>)}</select></label>}</div>
        <PlanChart history={{ label: '', color: 'var(--text)', points: [] }} goals={empty ? [] : [goal('Basic goal', n.basic), ...(n.full > n.basic ? [goal('Full goal', n.full)] : [])]} note={(x) => `age ${+x.slice(0, 4) - data.birthYear}`}
          lines={[{ label: `This page, at ${short(d.growth)} a year`, color: 'var(--c1)', points: mine.map((x: any) => ({ date: x.date, v: x.cents })) }, ...(r.plan ? [{ label: `${r.plan.name}, from the Plan page`, color: 'var(--c2)', points: r.plan.points.map((x: any) => ({ date: x.date, v: x.cents })) }] : [])]} />
        <p className="muted small">Everything is in today’s money. An estimate, not a forecast: it assumes the same return every year.</p>
      </Card>

      <div className="cols start">
        <Card title="What you’ll need"><div className="calc">
          <h3>Each month</h3>{$('loanPayment', 'House loan payment')}{$('housing', 'Property tax, insurance and repairs')}{$('spend', 'Monthly spend')}{$('setAside', 'Monthly savings')}<Out label="Annual spend" strong>{money(n.annual)}</Out>
          <h3>Turned into a goal</h3>{rate('tax', 'Tax rate', 0, 95)}<Out label="Annual spend before tax">{money(n.gross)}</Out>{rate('withdrawal', 'Withdrawal rate', 0.1, 50)}<Out label="Needed for retirement">{money(n.pot)}</Out>
          {$('fixed', 'Initial fixed cost')}{$('health', 'Health insurance, per month until 65', d.health > 0 ? `Adds ${money(n.health)} to the goal` : 'Work coverage ends when you retire')}
          {d.payoff && <Row label="Owed on the house then" note={data.mortgage > 0 ? 'Blank uses today’s mortgage balance' : 'You have no mortgage account to read this from'}><Dollars label="Owed on the house then" blank min={0} placeholder={money(data.mortgage)} value={d.owed} onChange={(owed: number | null) => up({ owed })} /></Row>}
          <Out label="Basic retirement goal" strong>{money(n.basic)}</Out>{$('kids', 'Kids')}<Out label="Full retirement goal" strong>{money(n.full)}</Out>
          <label className="tick"><input type="checkbox" checked={d.payoff} onChange={(e) => up({ payoff: e.target.checked })} /><span>Pay off the house when I retire<small className="muted">Swaps the monthly loan payment for a one-time cost</small></span></label></div></Card>
        <Card title="What you’ll have"><div className="calc">
          <h3>Until partial retirement</h3><Out label="Saved today" note="Investments only, from your balances">{money(data.investments)}</Out>{$('saving', 'Annual savings')}{rate('growth', 'Annual return', -50, 500)}{rate('inflation', 'Inflation rate', -5, 50)}{age('partialAge', 'Age at partial retirement')}<Out label="Savings at partial retirement" strong>{money(r.atPartial)}</Out>
          <h3>From partial to full retirement</h3>{age('fullAge', 'Age at full retirement')}{d.fullAge > d.partialAge && <>{$('laterSaving', 'Annual savings in between')}{rate('laterGrowth', 'Annual return in between', -50, 500)}</>}<Out label="Savings at full retirement" strong>{money(r.atFull)}</Out>
          {!empty && <><h3>Result</h3><Out label="Basic plan on track?"><Yes ok={r.surplusBasic >= 0} /></Out><Out label="Full plan on track?"><Yes ok={r.surplusFull >= 0} /></Out><Out label="Surplus at basic retirement">{money(r.surplusBasic)}</Out><Out label="Surplus at full retirement">{money(r.surplusFull)}</Out>{r.progress !== null && <Out label="Full retirement progress">{pct(r.progress, 2)}</Out>}</>}</div></Card>
      </div>

      {!empty && <Card title="How much depends on the return"><p className="muted">The same savings and goals, with only the return changed.</p><div className="scroll"><table><thead><tr><th>Yearly return</th><th className="n">Saved at {r.target}</th><th className="n">Basic goal</th><th className="n">Full goal</th></tr></thead><tbody>
        {r.rates.map((x: any) => <tr key={x.growth} className={x.growth === d.growth ? 'pick' : ''}><th scope="row">{short(x.growth)}</th><td className="n">{money(x.cents)}</td><td className="n">{when(x.basic)}</td><td className="n">{when(x.full)}</td></tr>)}
        {r.plan && <tr><th scope="row">{r.plan.name}</th><td className="n">{r.plan.cents === null ? `Ends at ${r.plan.lastAge}` : money(r.plan.cents)}</td><td className="n">{when(r.plan.basic, r.plan.lastAge)}</td><td className="n">{when(r.plan.full, r.plan.lastAge)}</td></tr>}</tbody></table></div></Card>}

      <Card title={`Saving ${short(d.pay.goal)} of gross income`}><div className="cols start"><div className="calc">{payRate('goal', 'Gross income save goal')}{pay$('salary', 'Salary')}{payRate('bonus', 'Bonus', 1000)}<Out label="Gross income">{money(p.income)}</Out>{payRate('plan', '401k')}{payRate('planBonus', '401k from bonus')}<Out label="To save" strong>{money(p.goal)}</Out></div>
        <div className="calc"><Out label="401k from salary">{money(p.planPay)}</Out><Out label="401k from bonus">{money(p.planBonus)}</Out><Out label="401k total" note={p.plan > lim.plan ? `${money(p.plan - lim.plan)} over the ${lim.year} limit of ${money(lim.plan)}` : `${lim.year} limit: ${money(lim.plan)}`}>{money(p.plan)}</Out>
          {pay$('hsa', 'HSA', `${lim.year} limit: ${money(lim.hsaSelf)} for one person, ${money(lim.hsaFamily)} for a family`)}{pay$('ira', 'IRA', `${lim.year} limit: ${money(lim.ira)}`)}{pay$('other', 'Other investments')}<Out label="Total saved" strong note={p.share !== null && `${pct(p.share, 2)} of gross income, ${money(Math.abs(p.saved - p.goal))} ${p.saved >= p.goal ? 'over' : 'short of'} the goal`}>{money(p.saved)}</Out></div></div>
        {p.saved > 0 && p.saved !== d.saving && <Notice>This adds up to {money(p.saved)}, but annual savings above is {money(d.saving)}. <button className="link" onClick={() => up({ saving: p.saved })}>Use {money(p.saved)}</button></Notice>}</Card>

      {!empty && data.investments > 0 && <Card title="Getting to 59½"><p>{r.bridge.years === 0 ? 'You’d be past 59½ at your target age, so your retirement accounts are open to you without a penalty.' : `Retiring at ${r.target} leaves ${r.bridge.years} years before a 401k opens without a penalty. That takes about ${money(r.bridge.need)}. If today’s split holds, your other investments would have about ${money(r.bridge.have)} by then, so ${r.bridge.have >= r.bridge.need ? 'it’s covered' : `you’d be ${money(r.bridge.need - r.bridge.have)} short`}.`}</p>
        <SplitBar parts={[{ label: 'Brokerage and crypto, open at any age', cents: data.open, color: 'var(--c1)' }, { label: 'Retirement accounts and HSA', cents: data.investments - data.open, color: 'var(--c2)' }]} /></Card>}

      <Card title="Your figures"><div className="row"><a className="button" href="/api/retirement/export" download>Save to a file</a><button disabled={dirty} onClick={() => file.current?.click()}>Load a retirement file</button><input ref={file} type="file" hidden accept=".json,application/json" onChange={(e) => { const f = e.target.files?.[0]; if (f) load(f); e.target.value = ''; }} /></div></Card>

      {err && <Notice tone="bad">{err}</Notice>}
      {dirty && <div className="commit"><span className="muted">Nothing is kept until you save.</span><button disabled={busy} onClick={() => setDraft(data.input)}>Discard</button><button className="primary" disabled={busy || !!err} onClick={save}>Save</button></div>}
    </>
  );
}
