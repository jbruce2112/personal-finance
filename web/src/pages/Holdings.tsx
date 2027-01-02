import { useState } from 'react';
import { api, day, KINDS, masked, money, pct, price, qty, todayIso, useApi } from '../lib';
import { Donut, type Slice } from '../charts';
import { Amount } from '../inputs';
import { Card, Dialog, Field, Form, LoadError, Notice } from '../ui';

/** A file can list one holding in several lots, so an account can come up more than once. */
function places(h: any): { id: number; name: string; quantity: number }[] {
  const m = new Map<number, { id: number; name: string; quantity: number }>();
  for (const a of h.accounts) { const x = m.get(a.id); if (x) x.quantity += a.quantity; else m.set(a.id, { id: a.id, name: a.name, quantity: a.quantity }); }
  return [...m.values()];
}

export function HoldingsPage() {
  const { data, error, reload } = useApi('/holdings', true), [edit, setEdit] = useState<any>(null), [amounts, setAmounts] = useState<any>(null), [adding, setAdding] = useState(false), [busy, setBusy] = useState(false), [msg, setMsg] = useState('');
  if (error && !data) return <LoadError error={error} retry={reload} />;
  if (!data) return null;
  const { holdings: hs, quotes, unlistedCents, accounts, addTo } = data, total = hs.reduce((s: number, h: any) => s + h.cents, 0) + unlistedCents, max = hs[0]?.cents || 1;
  const held: Slice[] = hs.map((h: any) => ({ key: h.key, label: h.symbol || h.name, cents: h.cents }));
  if (unlistedCents) held.push({ key: ' unlisted', label: 'Not itemized', cents: unlistedCents });
  const byAccount: Slice[] = accounts.map((a: any) => ({ key: String(a.id), label: a.name, cents: a.cents }));
  const shown = accounts.filter((a: any) => !a.closed || a.cents);
  // One slice says nothing.
  const charts = [{ title: 'By holding', slices: held }, { title: 'By account', slices: byAccount }].filter((c) => c.slices.filter((s) => s.cents > 0).length > 1);
  const refresh = async () => { setBusy(true); setMsg(''); try { await api('/prices/refresh', 'POST', {}); reload(); } catch (e) { setMsg((e as Error).message); } finally { setBusy(false); } };
  return (
    <>
      {error && <LoadError error={error} retry={reload} />}
      <Card title="Investments" action={<div className="row end-row">{quotes.enabled ? <button onClick={refresh} disabled={busy}>{busy ? 'Updating…' : 'Update prices'}</button> : <a href="#/settings">Turn on automatic prices</a>}{addTo.length > 0 && <button onClick={() => setAdding(true)}>Add a holding</button>}</div>}>
        <p className="big">{money(total)}</p>
        {quotes.enabled && quotes.last && <p className="muted">Prices updated {new Date(quotes.last.at).toLocaleString('en-US', { dateStyle: 'medium', timeStyle: 'short' })}.</p>}
        {msg && <Notice tone="bad">{msg}</Notice>}
        {quotes.enabled && quotes.last?.failed.length > 0 && <Notice tone="warn"><b>Some prices weren’t updated</b><ul>{quotes.last.failed.map((f: any) => <li key={f.key}>{f.key.slice(2)}: {masked() ? f.reason.replace(/\d+\.\d+/g, '•••') : f.reason}</li>)}</ul></Notice>}
        {!hs.length && <p className="muted">No holdings yet. <a href="#/import">Import a positions file</a>, or {addTo.length > 0 ? 'add one by hand' : 'add an investment account first'}.</p>}
      </Card>
      {charts.length > 0 && <div className={charts.length > 1 ? 'cols' : ''}>{charts.map((c) => <Card key={c.title} title={c.title}><Donut slices={c.slices} label={c.title} /></Card>)}</div>}
      {shown.length > 0 && <Card title="Accounts"><ul className="list">{shown.map((a: any) => <li key={a.id}><a href={`#/holdings/${a.id}`}><span><b>{a.name}</b><small className="muted">{KINDS[a.kind]} · {a.count === null ? 'total balance only' : `${a.count} holding${a.count === 1 ? '' : 's'}`}{a.asOf && ` · as of ${day(a.asOf)}`}</small></span><span>{money(a.cents)}</span></a></li>)}</ul></Card>}
      {(hs.length > 0 || unlistedCents !== 0) && <Card title="Every holding">
        <ul className="bars">{hs.map((h: any) => <li key={h.key}>
          <div className="bar-head"><span><b>{h.symbol || h.name}</b>{h.symbol && h.name && <small className="muted"> {h.name}</small>}</span><span><b>{money(h.cents)}</b> <span className="muted">{pct(h.cents / (total || 1))}</span></span></div>
          <div className="bar"><i style={{ width: `${Math.max(0, h.cents / max) * 100}%` }} /></div>
          <div className="bar-foot muted"><span>{h.key === 'CASH' ? 'Cash' : <>{qty(h.quantity)} × {price(h.price)}{h.priceDate && `, priced ${day(h.priceDate)}`}</>} · {places(h).map((a, i) => <span key={a.id}>{i > 0 && ', '}<a href={`#/holdings/${a.id}`}>{a.name}</a></span>)}{h.costKnown && h.costCents > 0 && <> · {h.cents >= h.costCents ? 'gain' : 'loss'} {money(Math.abs(h.cents - h.costCents))}</>}{priceNote(h)}</span>
            <span className="acts">{h.key !== 'CASH' && <button className="link small" aria-label={`Change price source of ${h.symbol || h.name}`} onClick={() => setEdit(h)}>Change price source</button>}<button className="link small" aria-label={`Edit ${h.symbol || h.name}`} onClick={() => setAmounts(h)}>Edit</button></span></div></li>)}</ul>
        {unlistedCents !== 0 && <p className="muted">Includes {money(unlistedCents)} in accounts that only have a total balance.</p>}
      </Card>}
      {amounts && <EditAmounts h={amounts} onClose={() => setAmounts(null)} onDone={() => { setAmounts(null); reload(); }} />}
      {adding && <AddHolding accounts={addTo} partial={unlistedCents !== 0} onClose={() => setAdding(false)} onDone={() => { setAdding(false); reload(); }} />}
      {edit && <PriceSource h={edit} onClose={() => setEdit(null)} onDone={() => { setEdit(null); reload(); }} />}
    </>
  );
}

/** Where a price comes from, when that isn't simply its own ticker. */
const priceNote = (h: any) => (h.key === 'CASH' ? '' : h.proxy ? ` · price follows ${h.proxy.symbol}` : !h.quoteSymbol ? ' · price entered by hand' : h.quoteSymbol !== h.symbol ? ` · price of ${h.quoteSymbol}` : '');

const number = (s: string) => { const n = Number(s.replace(/[$,\s]/g, '')); return s.trim() && Number.isFinite(n) ? n : null; };

function EditAmounts({ h, onClose, onDone }: any) {
  const cash = h.key === 'CASH';
  const [rows, setRows] = useState(() => places(h).map((a) => { const v = String(+a.quantity.toFixed(8)); return { id: a.id, name: a.name, was: v, v }; }));
  const set = (id: number, v: string) => setRows(rows.map((r) => (r.id === id ? { ...r, v } : r)));
  return <Dialog title={`Edit ${h.symbol || h.name}`} onClose={onClose}><Form submit="Save" onSubmit={async () => {
    const changed = rows.filter((r) => r.v !== r.was).map((r) => { const quantity = number(r.v); if (quantity === null) throw new Error(`Enter the amount in ${r.name} as a number, or 0 to remove it.`); return { id: r.id, quantity }; });
    if (changed.length) await api('/holdings', 'PUT', { key: h.key, accounts: changed });
    onDone();
  }}>
    {rows.map((r) => <div className="amount" key={r.id}><Field label={`${cash ? 'Dollars' : 'Quantity'} in ${r.name}`} hint={number(r.v) === 0 ? 'Will be removed from this account.' : undefined}><Amount required inputMode="decimal" value={r.v} onChange={(e) => set(r.id, e.target.value)} /></Field><button type="button" className="link" aria-label={`Remove from ${r.name}`} disabled={number(r.v) === 0} onClick={() => set(r.id, '0')}>Remove</button></div>)}
    <p className="muted">Counts from today; earlier days keep the old amount.{h.costKnown && h.costCents > 0 && ' Changing an amount clears its gain or loss until you import a file with the new cost.'} To change the ticker or name, open {rows.map((r, i) => <span key={r.id}>{i > 0 && ' or '}<a href={`#/holdings/${r.id}`}>{r.name}</a></span>)}.</p>
  </Form></Dialog>;
}

function AddHolding({ accounts, partial, onClose, onDone }: any) {
  const [f, set] = useState({ account: String(accounts[0].id), symbol: '', name: '', quantity: '', price: '' });
  const input = (k: 'symbol' | 'name' | 'quantity' | 'price', more = {}) => { const Box = k === 'quantity' || k === 'price' ? Amount : 'input'; return <Box value={f[k]} onChange={(e) => set({ ...f, [k]: e.target.value })} {...more} />; };
  return <Dialog title="Add a holding" onClose={onClose}><Form submit="Add holding" onSubmit={async () => {
    const quantity = number(f.quantity), price = f.price.trim() ? number(f.price) : null;
    if (quantity === null) throw new Error('Enter the quantity as a number.');
    if (f.price.trim() && (price === null || price < 0)) throw new Error('Enter the price as a number.');
    await api('/holdings', 'POST', { account: Number(f.account), symbol: f.symbol, name: f.name, quantity, price });
    await api('/prices/refresh', 'POST', {}).catch(() => {});
    onDone();
  }}>
    <Field label="Account" hint={partial ? 'Accounts that only have a total balance aren’t here. Open one to list everything it holds.' : undefined}><select value={f.account} onChange={(e) => set({ ...f, account: e.target.value })}>{accounts.map((a: any) => <option key={a.id} value={a.id}>{a.name}</option>)}</select></Field>
    <div className="two"><Field label="Ticker" hint="Leave blank if it has none.">{input('symbol', { autoFocus: true })}</Field><Field label="Name">{input('name')}</Field></div>
    <div className="two"><Field label="Quantity">{input('quantity', { required: true, inputMode: 'decimal' })}</Field><Field label="Price" hint="Leave blank to use the latest known price.">{input('price', { inputMode: 'decimal' })}</Field></div>
    <p className="muted">For cash, put “Cash” as the name and the dollars as the quantity.</p>
  </Form></Dialog>;
}

function PriceSource({ h, onClose, onDone }: any) {
  const [mode, setMode] = useState(h.proxy ? 'proxy' : h.quoteSymbol ? 'quote' : 'hand'), [sym, setSym] = useState(h.proxy?.symbol ?? h.quoteSymbol ?? ''), [nav, setNav] = useState(String(h.proxy?.nav ?? '')), [d, setD] = useState(h.proxy?.date ?? todayIso());
  return <Dialog title={`Price of ${h.symbol || h.name}`} onClose={onClose}><Form submit="Save" onSubmit={async () => {
    await api('/securities', 'PUT', { key: h.key, ...(mode === 'quote' ? { quoteSymbol: sym.trim() } : mode === 'hand' ? { quoteSymbol: '', ...(nav ? { price: Number(nav) } : {}) } : { proxy: { symbol: sym.trim(), nav: Number(nav), date: d } }) });
    await api('/prices/refresh', 'POST', {}).catch(() => {});
    onDone();
  }}>
    <Field label="Where the price comes from"><select value={mode} onChange={(e) => setMode(e.target.value)}><option value="quote">Look up a ticker</option><option value="proxy">Follow an index from a known price</option><option value="hand">I’ll enter it</option></select></Field>
    {mode !== 'hand' && <Field label={mode === 'proxy' ? 'Ticker to follow' : 'Ticker'} hint={mode === 'quote' ? 'As Yahoo Finance writes it. Coins look like BTC-USD.' : 'For funds with no public price, such as a 401(k) trust that tracks the US market (VTI).'}><input required value={sym} onChange={(e) => setSym(e.target.value)} /></Field>}
    {mode !== 'quote' && <div className="two"><Field label={mode === 'proxy' ? 'Known price' : 'Price today'}><Amount required={mode === 'proxy'} inputMode="decimal" type="number" step="any" min="0" value={nav} onChange={(e) => setNav(e.target.value)} /></Field>{mode === 'proxy' && <Field label="On this date"><input type="date" required max={todayIso()} value={d} onChange={(e) => setD(e.target.value)} /></Field>}</div>}
  </Form></Dialog>;
}
