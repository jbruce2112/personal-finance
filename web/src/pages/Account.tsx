import { useState } from 'react';
import { api, day, isDebt, isInvestment, KINDS, masked, money, pct, price, qty, toCents, todayIso, useApi } from '../lib';
import { Change, Donut, Ranges, TimeChart, type Slice } from '../charts';
import { Amount } from '../inputs';
import { Card, Confirm, Dialog, Field, Form, KindSelect, LoadError, Notice } from '../ui';

export function AccountPage({ id, back = '/' }: { id: number; back?: string }) {
  const [offset, setOffset] = useState(0), [range, setRange] = useState(''), { data: a, error, reload } = useApi(`/accounts/${id}?offset=${offset}${range && `&range=${range}`}`, true), [open, setOpen] = useState<'balance' | 'holdings' | 'edit' | 'area' | 'loan' | null>(null), [fixing, setFixing] = useState<any>(null), [all, setAll] = useState(false);
  const from = back === '/' ? 'Overview' : 'Investments';
  if (error && !a) return <LoadError error={error} retry={reload}> <a href={`#${back}`}>Back to {from.toLowerCase()}</a></LoadError>;
  if (!a) return null;
  const sign = isDebt(a.kind) ? -1 : 1, close = () => { setOpen(null); setFixing(null); }, done = () => { close(); reload(); };
  // Lots of one holding share a slice.
  const held = new Map<string, Slice>();
  for (const p of a.positions ?? []) { const s = held.get(p.key); if (s) s.cents += p.cents; else held.set(p.key, { key: p.key, label: p.symbol || p.name, cents: p.cents }); }
  const slices = [...held.values()];
  return (
    <>
      <p><a href={`#${back}`}>← {from}</a></p>
      {error && <LoadError error={error} retry={reload} />}
      <Card>
        <div className="hero"><div><span className="muted">{a.name} · {KINDS[a.kind]}{a.closed ? ' · closed' : ''}</span><h1>{money(a.cents === null ? null : a.cents * sign, true)}</h1>{a.chart && <Change owed={isDebt(a.kind)} change={a.chart.change} />}<span className="muted">{a.asOf ? `As of ${day(a.asOf)}` : 'No balance yet, so it isn’t counted. Enter one to include it'}{isDebt(a.kind) ? ', amount you owe' : ''}</span></div>
          <div className="row">{isInvestment(a.kind) && <button onClick={() => setOpen('holdings')}>Edit holdings</button>}<button onClick={() => setOpen('balance')}>Update balance</button><button onClick={() => setOpen('edit')}>Edit account</button></div></div>
        {a.chart && <><Ranges value={range || a.chart.range} onChange={setRange} /><TimeChart names={[isDebt(a.kind) ? 'Owed' : 'Balance']} points={a.chart.points.map((p: any) => ({ date: p.date, cents: [p.cents * sign] }))} /></>}
      </Card>
      {slices.filter((s) => s.cents > 0).length > 1 && <Card title="Breakdown"><Donut slices={slices} label={`Holdings in ${a.name}`} /></Card>}
      {a.positions && <Card title="Holdings"><div className="scroll"><table><thead><tr><th>Holding</th><th className="n">Quantity</th><th className="n">Price</th><th className="n">Value</th><th className="n">Share</th></tr></thead><tbody>
        {a.positions.map((p: any) => <tr key={p.id}><td><b>{p.symbol || p.name}</b>{p.symbol && p.name && <small className="muted block">{p.name}</small>}</td><td className="n">{qty(p.quantity)}</td><td className="n">{price(p.current)}</td><td className="n">{money(p.cents, true)}</td><td className="n muted">{pct(p.cents / (a.cents || 1))}</td></tr>)}</tbody></table></div></Card>}
      {a.transactionCount > 0 && <Card title={`Transactions (${a.transactionCount.toLocaleString()})`}>
        {isInvestment(a.kind) && <p className="muted">For reference. This account’s value comes from its holdings.</p>}
        <div className="scroll"><table><thead><tr><th>Date</th><th>Description</th><th className="n">Amount</th></tr></thead><tbody>{a.transactions.map((t: any) => <tr key={t.id}><td className="nowrap">{day(t.date)}</td><td>{t.payee}{(t.category || t.memo) && <small className="muted block">{[t.category, t.memo].filter(Boolean).join(' · ')}</small>}</td><td className="n">{money(t.cents, true)}</td></tr>)}</tbody></table></div>
        {a.transactionCount > 100 && <div className="row end"><button disabled={!offset} onClick={() => setOffset(offset - 100)}>Newer</button><button disabled={offset + 100 >= a.transactionCount} onClick={() => setOffset(offset + 100)}>Older</button></div>}</Card>}
      {a.kind === 'property' && !a.closed && <HousePrices a={a} onChoose={() => setOpen('area')} reload={reload} />}
      {a.paidOff && !a.closed && <PaidOff a={a} reload={reload} />}
      {['loan', 'mortgage'].includes(a.kind) && !a.closed && (!a.paidOff || a.loan) && <PayDown a={a} onSet={() => setOpen('loan')} reload={reload} />}
      {a.balances.length > 0 && <Card title={a.loan ? 'Balances you entered' : a.follows ? 'Values you entered' : 'Balance history'}><div className="scroll"><table><thead><tr><th>Date</th><th className="n">{isDebt(a.kind) ? 'Owed' : 'Balance'}</th><th></th></tr></thead><tbody>{a.balances.slice(0, all ? undefined : 12).map((b: any) => <tr key={b.id}><td>{day(b.date)}</td><td className="n">{money(b.cents * sign, true)}</td><td className="n"><button className="link" aria-label={`Edit the balance of ${day(b.date)}`} onClick={() => setFixing(b)}>Edit</button>{' · '}<Confirm label="Delete" sure="Delete this balance?" onConfirm={() => api(`/balances/${b.id}`, 'DELETE').then(reload)} /></td></tr>)}</tbody></table></div>{a.balances.length > 12 && <div className="row after"><button onClick={() => setAll(!all)}>{all ? 'Show the latest 12' : `Show all ${a.balances.length}`}</button>{!all && <span className="muted small">The latest 12 are listed.</span>}</div>}</Card>}
      {open === 'balance' && <AddBalance a={a} sign={sign} onClose={close} onDone={done} />}
      {fixing && <AddBalance a={a} sign={sign} old={fixing} onClose={close} onDone={done} />}
      {open === 'holdings' && <EditHoldings a={a} onClose={close} onDone={done} />}
      {open === 'area' && <ChooseArea a={a} onClose={close} onDone={done} />}
      {open === 'loan' && <LoanTerms a={a} onClose={close} onDone={done} />}
      {open === 'edit' && <EditAccount a={a} onClose={close} onDone={done} back={back} />}
    </>
  );
}

function HousePrices({ a, onChoose, reload }: any) {
  const from = a.balances[0], f = a.follows;
  return <Card title="House prices">
    {f ? <>
      <p>This value moves with house prices in <b>{f.name}</b>. The index is known through {f.through}.{from ? <> It starts from the {money(from.cents)} you entered for {day(from.date)}.</> : ' Enter a balance to give it a starting point.'}</p>
      <p className="muted">It follows the area, not your house. After an appraisal, enter its value as the balance and the index carries on from there.</p>
      {f.error && <Notice tone="warn">The last look for new figures didn’t work: {f.error}. The server keeps trying.</Notice>}
      <div className="row"><button onClick={onChoose}>Change area</button><Confirm label="Stop following" sure="Go back to the value you entered?" onConfirm={() => api(`/accounts/${a.id}/area`, 'PUT', { area: null }).then(reload)} /></div>
    </> : <>
      <p>Let this value go up and down with house prices in your metro area. You can still enter your own value at any time.</p>
      <button onClick={onChoose}>Follow house prices</button>
    </>}
  </Card>;
}

function ChooseArea({ a, onClose, onDone }: any) {
  const { data, error, reload } = useApi('/house-areas'), [area, setArea] = useState(a.follows?.code ?? '');
  const empty = data && !data.areas.length;
  return <Dialog title="Follow house prices" onClose={onClose}>{error ? <LoadError error={error} retry={reload} /> : data && <Form key={String(empty)} submit={empty ? 'Get the list of areas' : 'Save'} onSubmit={async () => {
    if (empty) { await api('/house-areas/refresh', 'POST', {}); reload(); return; }
    await api(`/accounts/${a.id}/area`, 'PUT', { area }); onDone();
  }}>
    {!empty && <Field label="Metro area" hint="Listed by its largest city. Big metros are split into parts, so check for a nearby city too."><select required value={area} onChange={(e) => setArea(e.target.value)}><option value="">Choose an area</option>{data.areas.map((x: any) => <option key={x.code} value={x.code}>{x.name}</option>)}</select></Field>}
    <p className="muted">The server downloads the Federal Housing Finance Agency’s index for every metro area from fhfa.gov, and looks for new figures once a week. They come out every quarter. Your address, your area and this value stay on your server.</p>
  </Form>}</Dialog>;
}

function PaidOff({ a, reload }: any) {
  const [error, setError] = useState('');
  return <Card title="Paid off">
    <p>You owe nothing here, so the app no longer asks for its balance. Mark it as closed to take it off your list of debts. Its history stays in your charts, and you can reopen it under “Edit account”.</p>
    {error && <Notice tone="bad">{error}</Notice>}
    <button onClick={() => api(`/accounts/${a.id}`, 'PATCH', { closed: true }).then(reload).catch((e) => setError(e.message))}>Mark as closed</button>
  </Card>;
}

function PayDown({ a, onSet, reload }: any) {
  const t = a.loan, { next, payoff } = a.outlook ?? {}, from = a.balances[0];
  return <Card title="Monthly payments">
    {t ? <>
      {a.cents === 0 ? <p>By this estimate, the loan is paid off. Check it against your last statement.</p> : <p>This balance goes down by itself on day {t.day} of each month, from a {money(t.payment, true)} payment at {pct(t.rate, 3).replace(/\.?0+%$/, '%')} interest.{from ? <> It starts from the {money(-from.cents, true)} you entered for {day(from.date)}.</> : ' Enter a balance to give it a starting point.'}</p>}
      {next && <dl className="stats"><div><dt>Next payment, {day(next.date)}</dt><dd>{money(next.principal, true)} off the loan</dd><dd className="muted small">{money(next.interest, true)} interest</dd></div>{payoff && <div><dt>Paid off</dt><dd>{new Date(`${payoff}T12:00`).toLocaleDateString('en-US', { month: 'long', year: 'numeric' })}</dd></div>}</dl>}
      {next && !payoff && <Notice tone="warn">The payment doesn’t cover the interest, so this loan isn’t going down. Check the rate and the payment.</Notice>}
      <p className="muted">It’s an estimate. When a statement arrives, enter its balance and the payments carry on from there.</p>
      <div className="row"><button onClick={onSet}>Change rate or payment</button><Confirm label="Stop" sure="Go back to the balance you entered?" onConfirm={() => api(`/accounts/${a.id}/loan`, 'PUT', { loan: null }).then(reload)} /></div>
    </> : <>
      <p>Let this balance go down by itself each month, from the rate and payment. You can still enter the real balance at any time.</p>
      <button onClick={onSet}>Set up monthly payments</button>
    </>}
  </Card>;
}

function LoanTerms({ a, onClose, onDone }: any) {
  const t = a.loan, [f, setF] = useState({ rate: t ? String(+(t.rate * 100).toFixed(4)) : '', payment: t ? String(t.payment / 100) : '', day: String(t?.day ?? 1) });
  const set = (k: string) => (e: { target: { value: string } }) => setF({ ...f, [k]: e.target.value });
  return <Dialog title="Monthly payments" onClose={onClose}><Form submit="Save" onSubmit={async () => {
    const rate = Number(f.rate.replace(/[%\s]/g, '')), payment = toCents(f.payment);
    if (!f.rate.trim() || !(rate >= 0 && rate <= 100)) throw new Error('Enter the rate as a percentage, such as 5.25.');
    if (payment === null || payment <= 0) throw new Error('Enter the payment as a number.');
    await api(`/accounts/${a.id}/loan`, 'PUT', { loan: { rate: +(rate / 100).toFixed(8), payment, day: Number(f.day) } }); onDone();
  }}>
    <div className="two"><Field label="Yearly rate, %"><input autoFocus required inputMode="decimal" value={f.rate} onChange={set('rate')} /></Field><Field label="Day of the month"><select value={f.day} onChange={set('day')}>{Array.from({ length: 31 }, (_, i) => <option key={i} value={i + 1}>{i + 1}</option>)}</select></Field></div>
    <Field label="Monthly payment" hint="Only what goes to the loan itself. Leave out property tax and insurance if they’re part of your bill, and include any extra you pay every month."><Amount required inputMode="decimal" value={f.payment} onChange={set('payment')} /></Field>
    <p className="muted">{t ? 'If your terms just changed, enter today’s balance first. The new terms are used for every payment since your last balance.' : 'Payments since your last balance are counted right away.'}</p></Form></Dialog>;
}

function AddBalance({ a, sign, old, onClose, onDone }: any) {
  const [v, setV] = useState(old ? ((old.cents * sign) / 100 || 0).toFixed(2) : ''), [d, setD] = useState(old?.date ?? todayIso());
  return <Dialog title={old ? 'Edit balance' : 'Update balance'} onClose={onClose}><Form submit="Save balance" onSubmit={async () => { const c = toCents(v); if (c === null) throw new Error('Enter the balance as a number.'); await api(old ? `/balances/${old.id}` : `/accounts/${a.id}/balances`, old ? 'PUT' : 'POST', { cents: c * sign, date: d }); onDone(); }}>
    <div className="two"><Field label={sign < 0 ? 'Amount you owe' : 'Balance'}><Amount autoFocus required inputMode="decimal" value={v} onChange={(e) => setV(e.target.value)} /></Field><Field label="At the end of"><input type="date" required max={todayIso()} value={d} onChange={(e) => setD(e.target.value)} /></Field></div>
    <p className="muted">{old ? 'Your net worth from that day on is worked out again.' : a.loan ? 'This becomes the new starting point, and the monthly payments carry on from the day you choose.' : a.follows ? 'This becomes the new starting point, and the index moves it from there.' : a.positions ? 'This account is valued from its holdings. A balance dated after their day replaces that value until you update the holdings. For their own day, edit the holdings instead.' : 'Add older balances too, so your net worth history doesn’t jump on the day you added this account.'}</p></Form></Dialog>;
}

export function EditHoldings({ a, onClose, onDone }: any) {
  const blank = { symbol: '', name: '', quantity: '', price: '' };
  const old = a.positions ? null : a.lastPositions;
  const [rows, setRows] = useState<any[]>(() => [...(a.positions ?? old?.rows ?? []).map((p: any) => ({ symbol: p.symbol, name: p.name, quantity: String(p.quantity), price: '', now: p.current })), blank]);
  const up = (i: number, k: string, v: string) => { const n = rows.map((r, j) => (j === i ? { ...r, [k]: v } : r)); if (i === rows.length - 1) n.push(blank); setRows(n); };
  return <Dialog title={`Holdings in ${a.name}`} onClose={onClose}><Form submit="Save holdings" onSubmit={async () => {
    const list = rows.filter((r) => r.symbol.trim() || r.name.trim() || r.quantity.trim() || r.price.trim()).map((r) => {
      const quantity = Number(r.quantity.replace(/[,$]/g, '')), p = r.price.trim() ? Number(r.price.replace(/[,$]/g, '')) : null;
      if (!r.quantity.trim() || !Number.isFinite(quantity)) throw new Error(`Enter a quantity for ${r.symbol || r.name || 'every row'}.`);
      if (p !== null && !(p >= 0)) throw new Error(`Enter the price of ${r.symbol || r.name} as a number.`);
      return { symbol: r.symbol, name: r.name, quantity, price: p };
    });
    await api(`/accounts/${a.id}/positions`, 'PUT', { positions: list }); onDone();
  }}>
    {old && <p>These are your holdings from {day(old.date)}. A newer balance replaced their value; saving this list values the account from its holdings again.</p>}
    <p className="muted">Leave the price blank to keep the latest known one. For cash, put “Cash” as the name and the dollars as the quantity.</p>
    <div className="scroll"><table className="edit"><thead><tr><th>Ticker</th><th>Name</th><th>Quantity</th><th>Price</th><th></th></tr></thead><tbody>{rows.map((r, i) => <tr key={i}>
      {(['symbol', 'name', 'quantity', 'price'] as const).map((k) => { const Box = k === 'quantity' || k === 'price' ? Amount : 'input'; return <td key={k}><Box aria-label={`${k} row ${i + 1}`} inputMode={Box === Amount ? 'decimal' : undefined} placeholder={k === 'price' && r.now != null && !masked() ? String(+r.now.toFixed(4)) : ''} value={r[k]} onChange={(e) => up(i, k, e.target.value)} /></td>; })}
      <td>{i < rows.length - 1 && <button type="button" className="icon" aria-label={`Remove row ${i + 1}`} onClick={() => setRows(rows.filter((_, j) => j !== i))}>✕</button>}</td></tr>)}</tbody></table></div></Form></Dialog>;
}

function EditAccount({ a, onClose, onDone, back }: any) {
  const [f, set] = useState({ name: a.name, kind: a.kind, closed: a.closed }), turns = isDebt(f.kind) !== isDebt(a.kind) && a.balances.length > 0;
  return <Dialog title="Edit account" onClose={onClose}><Form submit="Save" onSubmit={async () => { await api(`/accounts/${a.id}`, 'PATCH', f); onDone(); }}
    danger={<Confirm label="Delete account" sure="Delete it and all its history?" onConfirm={async () => { await api(`/accounts/${a.id}`, 'DELETE'); location.hash = back; }} />}>
    <Field label="Name"><input required maxLength={100} value={f.name} onChange={(e) => set({ ...f, name: e.target.value })} /></Field><Field label="Type"><KindSelect value={f.kind} onChange={(kind) => set({ ...f, kind })} /></Field>{turns && <p className="muted">{isDebt(f.kind) ? 'Its balances will count as money you owe.' : 'Its balances will count as money you have.'}</p>}
    <label className="check"><input type="checkbox" checked={f.closed} onChange={(e) => set({ ...f, closed: e.target.checked })} /> Closed. Its history still counts, so add a final balance of 0.</label></Form></Dialog>;
}
