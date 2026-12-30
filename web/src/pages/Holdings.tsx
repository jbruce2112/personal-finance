import { useState } from 'react';
import { api, day, money, pct, price, qty, todayIso, useApi } from '../lib';
import { Donut, type Slice } from '../charts';
import { Card, Dialog, Field, Form, LoadError, Notice } from '../ui';

export function HoldingsPage() {
  const { data, error, reload } = useApi('/holdings'), [edit, setEdit] = useState<any>(null), [busy, setBusy] = useState(false), [msg, setMsg] = useState('');
  if (error) return <LoadError error={error} retry={reload} />;
  if (!data) return null;
  const { holdings: hs, quotes, unlistedCents, accounts } = data, total = hs.reduce((s: number, h: any) => s + h.cents, 0) + unlistedCents, max = hs[0]?.cents || 1;
  const held: Slice[] = hs.map((h: any) => ({ key: h.key, label: h.symbol || h.name, cents: h.cents }));
  if (unlistedCents) held.push({ key: ' unlisted', label: 'Not itemized', cents: unlistedCents });
  const byAccount: Slice[] = accounts.map((a: any) => ({ key: String(a.id), label: a.name, cents: a.cents }));
  // One slice says nothing.
  const charts = [{ title: 'By holding', slices: held }, { title: 'By account', slices: byAccount }].filter((c) => c.slices.filter((s) => s.cents > 0).length > 1);
  const refresh = async () => { setBusy(true); setMsg(''); try { await api('/prices/refresh', 'POST', {}); reload(); } catch (e) { setMsg((e as Error).message); } finally { setBusy(false); } };
  return (
    <>
      <Card title="Holdings" action={quotes.enabled ? <button onClick={refresh} disabled={busy}>{busy ? 'Updating…' : 'Update prices'}</button> : <a href="#/settings">Turn on automatic prices</a>}>
        <p className="big">{money(total)}</p>
        {quotes.enabled && quotes.last && <p className="muted">Prices updated {new Date(quotes.last.at).toLocaleString('en-US', { dateStyle: 'medium', timeStyle: 'short' })}.</p>}
        {msg && <Notice tone="bad">{msg}</Notice>}
        {quotes.enabled && quotes.last?.failed.length > 0 && <Notice tone="warn"><b>Some prices weren’t updated</b><ul>{quotes.last.failed.map((f: any) => <li key={f.key}>{f.key.slice(2)}: {f.reason}</li>)}</ul></Notice>}
        {!hs.length && <p className="muted">No holdings yet. <a href="#/import">Import a positions file</a>, or open an investment account and add them by hand.</p>}
      </Card>
      {charts.length > 0 && <div className={charts.length > 1 ? 'cols' : ''}>{charts.map((c) => <Card key={c.title} title={c.title}><Donut slices={c.slices} label={c.title} /></Card>)}</div>}
      {(hs.length > 0 || unlistedCents !== 0) && <Card title="Every holding">
        <ul className="bars">{hs.map((h: any) => <li key={h.key}>
          <div className="bar-head"><span><b>{h.symbol || h.name}</b>{h.symbol && h.name && <small className="muted"> {h.name}</small>}</span><span><b>{money(h.cents)}</b> <span className="muted">{pct(h.cents / (total || 1))}</span></span></div>
          <div className="bar"><i style={{ width: `${Math.max(0, h.cents / max) * 100}%` }} /></div>
          <div className="bar-foot muted"><span>{h.key === 'CASH' ? 'Cash' : <>{qty(h.quantity)} × {price(h.price)}{h.priceDate && `, priced ${day(h.priceDate)}`}</>} · {h.accounts.map((a: any) => a.name).join(', ')}{h.costKnown && h.costCents > 0 && <> · {h.cents >= h.costCents ? 'gain' : 'loss'} {money(Math.abs(h.cents - h.costCents))}</>}</span>
            {h.key !== 'CASH' && <button className="link small" onClick={() => setEdit(h)}>{h.proxy ? `Follows ${h.proxy.symbol}` : h.quoteSymbol ? `Quote: ${h.quoteSymbol}` : 'Priced by hand'}</button>}</div></li>)}</ul>
        {unlistedCents !== 0 && <p className="muted">Includes {money(unlistedCents)} in accounts that only have a total balance.</p>}
      </Card>}
      {edit && <PriceSource h={edit} onClose={() => setEdit(null)} onDone={() => { setEdit(null); reload(); }} />}
    </>
  );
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
    {mode !== 'quote' && <div className="two"><Field label={mode === 'proxy' ? 'Known price' : 'Price today'}><input required={mode === 'proxy'} type="number" step="any" min="0" value={nav} onChange={(e) => setNav(e.target.value)} /></Field>{mode === 'proxy' && <Field label="On this date"><input type="date" required max={todayIso()} value={d} onChange={(e) => setD(e.target.value)} /></Field>}</div>}
  </Form></Dialog>;
}
