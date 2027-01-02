import { useEffect, useRef, useState } from 'react';
import { ProjectionChart, SplitBar } from '../charts';
import { Dollars, Num, Percent } from '../inputs';
import { api, day, money, pct, useApi, useKept } from '../lib';
import { Card, Confirm, Field, Fold, Form, LoadError, Notice } from '../ui';

type Msg = { tone: 'good' | 'bad'; text: string } | null;
const short = (x: number) => pct(x, (+(x * 100).toFixed(4)) % 1 ? 2 : 0);

export function RetirementPage() {
  const { data, error, reload, set } = useApi('/retirement', true), [msg, setMsg] = useState<Msg>(null);
  if (error && !data) return <LoadError error={error} retry={reload} />;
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
  return <>{error && <LoadError error={error} retry={reload} />}{msg && <Notice tone={msg.tone}>{msg.text}</Notice>}<Calculator data={data} load={load} reload={reload} set={set} /></>;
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

function Calculator({ data, load, reload, set }: any) {
  const savedKey = JSON.stringify(data.input), [kept, setKept] = useKept<{ from: string; input: any } | null>('retirement', null);
  // Typed over figures that have since been saved elsewhere, it would undo them.
  const draft = kept?.from === savedKey ? kept.input : data.input, dirty = JSON.stringify(draft) !== savedKey;
  const setDraft = (input: any) => setKept(JSON.stringify(input) === savedKey ? null : { from: savedKey, input });
  useEffect(() => { if (kept && kept.from !== savedKey) setKept(null); }, [kept, savedKey, setKept]);
  const [live, setLive] = useState<any>(null), [err, setErr] = useState(''), [tried, setTried] = useState<{ of: string; text: string; status: number } | null>(null), [again, setAgain] = useState(0), [busy, setBusy] = useState(false), file = useRef<HTMLInputElement>(null);
  const [open, setOpen] = useState(data.started ? '' : 'spend'), fold = (id: string) => ({ open: open === id, onToggle: () => setOpen(open === id ? '' : id) });
  const draftKey = JSON.stringify(draft);
  useEffect(() => {
    if (!dirty) { setLive(null); setErr(''); setTried(null); return; }
    let on = true, retry: ReturnType<typeof setTimeout> | undefined;
    const t = setTimeout(() => api('/retirement/try', 'POST', { input: draft }).then((r) => { if (on) { setLive(r); setErr(''); setTried(null); } }, (e) => {
      if (!on) return;
      setTried({ of: draftKey, text: e.message, status: e.status });
      if (e.status === 0) retry = setTimeout(() => setAgain((n) => n + 1), 4000);
    }), 200);
    return () => { on = false; clearTimeout(t); clearTimeout(retry); };
  }, [draftKey, dirty, again]);
  // Only a refusal of what's on the page now stands in the way of saving it. The server checks again anyway.
  const problem = tried?.of === draftKey ? tried : null, refused = !!problem && problem.status >= 400 && problem.status < 500;
  const save = async () => {
    const sent = draft;
    setBusy(true); setErr('');
    try {
      await api('/retirement', 'PUT', { input: sent });
      const fresh = await api('/retirement');
      // What was changed while that was on its way isn't saved yet, so it stays on top of what is.
      setKept((now) => { const typed = now?.input ?? data.input; return JSON.stringify(typed) === JSON.stringify(sent) ? null : { from: JSON.stringify(fresh.input), input: typed }; });
      set(fresh);
    } catch (e) { setErr((e as Error).message); } finally { setBusy(false); }
  };

  const r = (live ?? data).result, n = r.need, p = r.pay, d = draft, up = (x: object) => setDraft({ ...d, ...x });
  const rate = (k: string, label: string, min: number, max: number) => <label><span>{label} (%)</span><Percent label={label} min={min} max={max} value={d[k]} onChange={(v: number) => up({ [k]: v })} /></label>;
  const when = (a: number | null) => (a === null ? 'Not by 100' : a <= r.age ? 'Now' : `Age ${a}`);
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
        <ProjectionChart history={{ label: '', color: 'var(--text)', points: [] }} goals={empty ? [] : [{ label: 'Goal', color: 'var(--muted)', points: r.points.map((x: any) => ({ date: x.date, v: n.goal })) }]} note={(x) => `age ${+x.slice(0, 4) - data.birthYear}`}
          lines={[{ label: `At ${short(d.growth)} a year`, color: 'var(--main)', points: mine.map((x: any) => ({ date: x.date, v: x.cents })) }]} />
        <p className="muted small">Everything is in today’s money. An estimate, not a forecast: it assumes the same return every year.</p>
      </Card>

      {(data.track || (data.started && !empty && years > 0)) && <Pace data={data} dirty={dirty} canStart={data.started && !empty && years > 0} reload={reload} />}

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
          <div className="fields">{rate('tax', 'Tax on withdrawals', 0, 95)}{rate('withdrawal', 'Withdrawal rate', 0.1, 50)}{rate('inflation', 'Inflation', -5, 50)}</div></Fold>
        {!empty && <p className="more small muted">{money(n.annual)} a year is {money(n.gross)} before tax. At {short(d.withdrawal)} withdrawn a year, that takes {money(n.pot)}{n.goal > n.pot ? `, and one-time costs make it ${money(n.goal)}` : ''}.</p>}
      </Card>

      {!empty && <Card title="How much depends on the return"><p className="muted">The same savings and goal, with only the return changed.</p><div className="scroll"><table><thead><tr><th>Yearly return</th><th className="n">Saved at {r.target}</th><th className="n">Reach your goal</th></tr></thead><tbody>
        {r.rates.map((x: any) => <tr key={x.growth} className={x.growth === d.growth ? 'pick' : ''}><th scope="row">{short(x.growth)}</th><td className="n">{money(x.cents)}</td><td className="n">{when(x.reached)}</td></tr>)}</tbody></table></div></Card>}

      {!empty && data.investments > 0 && <Card title="Getting to 59½"><p>{r.bridge.years === 0 ? 'You’d be past 59½ at your target age, so your retirement accounts are open to you without a penalty.' : `Retiring at ${r.target} leaves ${r.bridge.years} years before a 401k opens without a penalty. That takes about ${money(r.bridge.need)}${n.goal > n.pot ? ', with your one-time costs' : ''}. If today’s split holds, your other investments would have about ${money(r.bridge.have)} by then, so ${r.bridge.have >= r.bridge.need ? 'it’s covered' : `you’d be ${money(r.bridge.need - r.bridge.have)} short`}.`}</p>
        <SplitBar parts={[{ label: 'Brokerage and crypto, open at any age', cents: data.open, color: 'var(--c1)' }, { label: 'Retirement accounts and HSA', cents: data.investments - data.open, color: 'var(--c2)' }]} /></Card>}

      <Card title="Your figures"><div className="row"><a className="button" href="/api/retirement/export" download>Save to a file</a><button disabled={dirty} onClick={() => file.current?.click()}>Load a retirement file</button><input ref={file} type="file" hidden accept=".json,application/json" onChange={(e) => { const f = e.target.files?.[0]; if (f) load(f); e.target.value = ''; }} /></div></Card>

      {(err || problem) && <Notice tone="bad">{err || problem!.text}</Notice>}
      {dirty && <div className="commit"><span className="muted">You have changes that aren’t saved yet.</span><button disabled={busy} onClick={() => setDraft(data.input)}>Discard</button><button className="primary" disabled={busy || refused} onClick={save}>Save</button></div>}
    </>
  );
}

/** Real balances against the projection as it was on the day tracking started. */
function Pace({ data, dirty, canStart, reload }: any) {
  const t = data.track, [err, setErr] = useState('');
  const track = (on: boolean) => api('/retirement/track', 'PUT', { on }).then(() => { setErr(''); reload(); });
  const start = () => track(true).catch((e) => setErr(e.message));
  const off = t && t.expected !== null ? data.investments - t.expected : 0;
  return <Card title="Are you on track?">
    {!t && <><p className="muted">Keep a copy of today’s projection. As your balances change, you’ll see whether you’re ahead of it or behind.</p><button disabled={dirty} onClick={start}>Track this</button>{dirty && <p className="muted small">Save your changes first.</p>}</>}
    {t && <>
      {t.expected === null ? <p>You’ve passed {t.age}, the age this projection ran to.</p>
        : <>{t.earlyUntil ? <Notice tone="info"><b>Too early to tell.</b> Ordinary market moves hide everything else in the first month. From {day(t.earlyUntil)}, this says whether you’re ahead or behind.</Notice>
          : <Notice tone={off < 0 ? 'warn' : 'good'}>{off === 0 ? 'You’re right where you expected to be.' : <>You’re <b>{money(Math.abs(off))} {off < 0 ? 'behind' : 'ahead of'}</b> where you expected to be.</>} You have {money(data.investments)}, and expected {money(t.expected)} by now.</Notice>}
          <ProjectionChart today history={{ label: 'Your investments', color: 'var(--main)', points: [...t.before, ...t.history].map((x: any) => ({ date: x.date, v: x.cents })) }} lines={[{ label: `Expected on ${day(t.date)}`, color: 'var(--muted)', points: [...t.history.map((x: any) => ({ date: x.date, v: x.expected })), ...t.ahead.map((x: any) => ({ date: x.date, v: x.cents }))] }]} goals={[]} note={() => null} /></>}
      <p className="muted small">From {day(t.date)}, with {money(t.saving)} saved a year and {short(t.growth)} growth. This part is in actual dollars, so what’s expected includes {short(t.inflation)} inflation.</p>
      {t.newAccounts > 0 && <Notice tone="warn">{t.newAccounts === 1 ? 'An investment account was' : `${t.newAccounts} investment accounts were`} added since then, which changes the comparison. Start again to include {t.newAccounts === 1 ? 'it' : 'them'}.</Notice>}
      <div className="row">{canStart && !dirty && <Confirm label="Start again from today" sure="Replace the old projection?" onConfirm={() => track(true)} />}<Confirm label="Stop tracking" sure="Stop, and delete this projection?" onConfirm={() => track(false)} /></div></>}
    {err && <Notice tone="bad">{err}</Notice>}
  </Card>;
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
