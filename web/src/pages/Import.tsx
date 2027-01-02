import { useRef, useState, type DragEvent } from 'react';
import { api, day, dayOf, isDebt, isInvestment, KINDS, money, price, qty, todayIso, useApi } from '../lib';
import { Card, Confirm, KindSelect, Notice } from '../ui';

const FIELD_LABELS: Record<string, Record<string, string>> = {
  transactions: { date: 'Date', amount: 'Amount', debit: 'Money out', credit: 'Money in', direction: 'Debit/credit flag', description: 'Description', memo: 'Memo', category: 'Category', balance: 'Running balance', id: 'Transaction ID', status: 'Status', account: 'Account' },
  positions: { symbol: 'Ticker', name: 'Name', quantity: 'Quantity', price: 'Price', value: 'Market value', costBasis: 'Cost basis', account: 'Account' },
  balances: { date: 'Date', balance: 'Balance', account: 'Account' },
};
const LABEL: Record<string, string> = { transactions: 'Transactions', positions: 'Holdings', balances: 'Balances' };

export function ImportPage() {
  const [queue, setQueue] = useState<File[]>([]), [p, setP] = useState<any>(null), [o, setO] = useState<any>({}), [err, setErr] = useState(''), [failed, setFailed] = useState<string[]>([]), [busy, setBusy] = useState(false), [done, setDone] = useState<string[]>([]), [over, setOver] = useState(false);
  const input = useRef<HTMLInputElement>(null), history = useApi('/imports'), accounts = useApi('/overview?range=1m');
  /** Changes are numbered, and only the newest one's answer counts. `shown` holds the choices of the preview on screen, which are what gets imported. */
  const asked = useRef(0), shown = useRef<any>({}), saving = useRef(false);
  const next = async (files: File[]): Promise<void> => {
    asked.current++; shown.current = {};
    setQueue(files.slice(1)); setP(null); setO({}); setErr('');
    if (!files.length) { setBusy(false); return; }
    setBusy(true);
    const f = new FormData();
    f.append('file', files[0]);
    try { setP(await api('/imports', 'POST', f)); setBusy(false); } catch (e) { setFailed((l) => [...l, `${files[0].name}: ${(e as Error).message}`]); await next(files.slice(1)); }
  };
  const start = (l: FileList | null) => { if (l?.length) { setDone([]); setFailed([]); next([...l]); } };
  const change = async (patch: any) => {
    if (saving.current) return;
    const n = { ...o, ...patch }, mine = ++asked.current;
    setO(n); setBusy(true);
    try {
      const preview = await api(`/imports/${p.id}/preview`, 'POST', n);
      if (mine !== asked.current) return;
      shown.current = n; setP(preview); setErr('');
    } catch (e) {
      if (mine !== asked.current) return;
      setO(shown.current); setErr((e as Error).message);
    }
    setBusy(false);
  };
  const commit = async () => {
    saving.current = true; asked.current++; setBusy(true);
    try {
      const r = await api(`/imports/${p.id}/commit`, 'POST', shown.current);
      setDone([...done, `${p.filename}: ${describe(r)}`]); setErr(''); history.reload(); accounts.reload();
      await next(queue);
    } catch (e) { setErr((e as Error).message); setBusy(false); } finally { saving.current = false; }
  };
  const drop = (e: DragEvent) => { e.preventDefault(); setOver(false); start(e.dataTransfer.files); };
  return (
    <>
      <p><a href="#/">← Overview</a></p>
      {done.length > 0 && <Notice tone="good">{done.map((d) => <div key={d}>{d}</div>)}{!p && <a href="#/">See your net worth</a>}</Notice>}
      {failed.length > 0 && <Notice tone="bad"><b>{failed.length === 1 ? 'One file wasn’t imported' : `${failed.length} files weren’t imported`}</b>{failed.map((f, i) => <div key={i}>{f}</div>)}</Notice>}
      {err && <Notice tone="bad">{err}</Notice>}
      {p ? <Review p={p} o={o} busy={busy} left={queue.length} accounts={accounts.data?.accounts ?? []} change={change} commit={commit} cancel={async () => { await api(`/imports/${p.id}`, 'DELETE').catch(() => {}); setErr(''); next(queue); }} /> : (
        <Card title="Import files">
          <div className={`drop ${over ? 'over' : ''}`} onDragOver={(e) => { e.preventDefault(); setOver(true); }} onDragLeave={() => setOver(false)} onDrop={drop}>
            <p><b>{busy ? 'Reading…' : 'Drop files here'}</b></p><p className="muted">CSV, Excel (.xlsx), OFX, QFX or QIF, from a bank, card, brokerage or your own spreadsheet. You’ll review everything before it’s saved.</p>
            <button className="primary" disabled={busy} onClick={() => input.current?.click()}>Choose files</button>
            <input ref={input} type="file" multiple hidden accept=".csv,.tsv,.txt,.xlsx,.ofx,.qfx,.qif" onChange={(e) => { start(e.target.files); e.target.value = ''; }} />
          </div>
        </Card>)}
      {!p && history.data?.length > 0 && <Card title="Past imports"><div className="scroll"><table><thead><tr><th>File</th><th>Added</th><th>Date</th><th></th></tr></thead><tbody>{history.data.map((h: any) => <tr key={h.id}><td>{h.filename}</td><td>{describe(h.summary)}</td><td className="nowrap">{dayOf(h.committed_at)}</td>
        <td className="n">{h.status === 'undone' ? <span className="muted">Undone</span> : <Confirm label="Undo" sure="Remove everything it added?" onConfirm={() => api(`/imports/${h.id}/undo`, 'POST', {}).then(() => { history.reload(); accounts.reload(); })} />}</td></tr>)}</tbody></table></div></Card>}
    </>
  );
}
const plural = (n: number, w: string) => `${n.toLocaleString()} ${w}${n === 1 ? '' : 's'}`;
const describe = (r: any) => [r.transactions && plural(r.transactions, 'transaction'), r.positions && plural(r.positions, 'holding'), r.balances && plural(r.balances, 'balance')].filter(Boolean).join(', ') || 'nothing';

function Review({ p, o, busy, left, accounts, change, commit, cancel }: any) {
  const [tab, setTab] = useState<string | null>(null), [show, setShow] = useState(100);
  const t = p.totals, picked = p.transactions.filter((x: any) => x.selected).length;
  const toggle = (key: string, on: boolean, dflt: boolean) => { const inc = new Set(o.include), exc = new Set(o.exclude); inc.delete(key); exc.delete(key); if (on !== dflt) (on ? inc : exc).add(key); change({ include: [...inc], exclude: [...exc] }); };
  const sign = (hint: string, v?: string) => change({ signs: { ...o.signs, [hint]: v } });
  const warnings = [...new Set<string>([...p.warnings, ...p.sections.filter((s: any) => !s.skipped).flatMap((s: any) => s.warnings)])];
  const issues = p.sections.filter((s: any) => !s.skipped).flatMap((s: any) => s.issues.map((i: any) => ({ ...i, section: s.name })));
  const errors = issues.filter((i: any) => i.level === 'error'), skipped = issues.filter((i: any) => i.level === 'skipped');
  const tabs = [['possible', 'Possible duplicates', p.transactions.filter((x: any) => x.state === 'possible')], ['new', 'New transactions', p.transactions.filter((x: any) => x.state === 'new')], ['duplicate', 'Already imported', p.transactions.filter((x: any) => x.state === 'duplicate')],
    ['positions', 'Holdings', p.positions], ['balances', 'Balances', p.balances], ['skipped', 'Skipped rows', skipped]].filter(([, , l]) => (l as any[]).length) as [string, string, any[]][];
  const cur = tabs.find(([k]) => k === tab) ?? tabs[0];
  const asks = p.accounts.filter((a: any) => a.similar.length), one = p.sections.length === 1 && !p.sections[0].editable && !p.sections[0].positionsDate ? p.sections[0] : null;
  const swaps = p.accounts.filter((a: any) => a.hasTransactions && !a.target.skip && !isInvestment(a.target.create?.kind ?? accounts.find((x: any) => x.id === a.target.accountId)?.kind));
  const openSections = p.sections.length === 1 && !t.new && !t.positions && !t.balances && !t.duplicate && !t.possible;
  return (
    <div aria-busy={busy}>
      <Card title={`Review ${p.filename}`} action={left > 0 && <span className="muted">{plural(left, 'more file')} after this</span>}>
        {p.previously && <Notice tone="warn">You imported this exact file on {dayOf(p.previously)}.</Notice>}
        {errors.length > 0 && <Notice tone="bad"><b>{plural(errors.length, 'row')} couldn’t be read and won’t be imported</b><ul>{errors.slice(0, 8).map((i: any, k: number) => <li key={k}>Row {i.row}: {i.reason}. <code>{i.text}</code></li>)}{errors.length > 8 && <li>and {errors.length - 8} more</li>}</ul></Notice>}
        {warnings.map((w) => <Notice key={w} tone="warn">{w}</Notice>)}
        {p.accounts.length > 0 && <><h3>Where it goes</h3><div className="targets">{p.accounts.map((a: any) => <Target key={a.hint} a={a} accounts={accounts} busy={busy} set={(v: any) => change({ accounts: { ...o.accounts, [a.hint]: v } })} sign={(v: string) => sign(a.hint, v)} />)}</div></>}
        {one ? <p className="muted">How the file was read: {contents(one)}.</p> : <details open={openSections || undefined}><summary>How the file was read</summary>{p.sections.map((s: any) => <Section key={s.index} s={s} picked={o.sections?.[s.index]} many={p.sections.length > 1} set={(v: any) => change({ sections: { ...o.sections, [s.index]: { ...o.sections?.[s.index], ...v } } })} />)}</details>}
      </Card>
      {cur && <Card>
        <div className="seg" role="group" aria-label="Rows to show">{tabs.map(([k, l, r]) => <button key={k} aria-pressed={k === cur[0]} onClick={() => { setTab(k); setShow(100); }}>{l} ({r.length.toLocaleString()})</button>)}</div>
        {cur[0] === 'possible' && <p className="muted">These look like transactions you already have but aren’t an exact match. They’re left out unless you tick them.</p>}
        <div className="scroll tall"><table><tbody>{cur[2].slice(0, show).map((r: any, i: number) => cur[0] === 'skipped' ? <tr key={i}><td className="nowrap">Row {r.row}</td><td>{r.reason}</td><td className="muted">{r.text}</td></tr>
          : <tr key={r.key} className={r.selected ? '' : 'off'}><td><input type="checkbox" aria-label={`Import row ${r.row}`} disabled={busy} checked={r.selected} onChange={(e) => toggle(r.key, e.target.checked, r.state === undefined || r.state === 'new')} /></td>
            {cur[0] === 'positions' ? <><td><b>{r.symbol || r.name}</b>{r.symbol && r.name && <small className="muted block">{r.name}</small>}</td><td>{r.hint}</td><td className="n">{qty(r.quantity)} × {price(r.price)}</td><td className="n">{money(r.valueCents, true)}</td></>
              : cur[0] === 'balances' ? <><td className="nowrap">{day(r.date)}</td><td>{r.hint}{r.derived && <small className="muted block">From the running balance</small>}</td><td className="n">{money(r.cents, true)}</td></>
                : <><td className="nowrap">{day(r.date)}</td><td>{r.payee}{r.match && <small className="muted block">Matches {r.match}</small>}</td><td className="muted">{p.accounts.length > 1 ? r.hint : r.category}</td><td className="n">{money(r.cents, true)}</td></>}</tr>)}</tbody></table></div>
        {cur[2].length > show && <button className="link" onClick={() => setShow(show + 500)}>Show more</button>}
        {['possible', 'new', 'duplicate'].includes(cur[0]) && swaps.map((a: any) => {
          // Ticking "I'm in credit" settles the signs too, but that isn't a swap to take back.
          const own = o.signs?.[a.hint], back = own && !(a.credit && own === 'normal');
          return <p key={a.hint} className="swap"><button className="link" disabled={busy} onClick={() => sign(a.hint, back ? undefined : a.flipped ? 'normal' : 'flipped')}>{back ? 'Money in and out are swapped. Swap them back' : 'Money in and out look swapped?'}</button>{swaps.length > 1 && <span className="muted"> {a.hint}</span>}</p>;
        })}
      </Card>}
      <div className="commit"><span className="muted">{asks.length > 0 ? <b>Say where {asks.map((a: any) => a.hint).join(' and ')} {asks.length > 1 ? 'go' : 'goes'} first. </b> : t.duplicate > 0 && `${plural(t.duplicate, 'duplicate')} left out. `}You can undo this import later.</span><button onClick={cancel} disabled={busy}>{left ? 'Skip this file' : 'Cancel'}</button><button className="primary" disabled={busy || asks.length > 0 || !(picked + t.positions + t.balances)} onClick={commit}>{busy ? 'Working…' : `Import ${describe({ transactions: picked, positions: t.positions, balances: t.balances })}`}</button></div>
    </div>
  );
}

/** What a section that can't be changed holds, in words. */
function contents(s: any): string {
  if (s.signature !== 'across') return `${LABEL[s.kind]}, as the bank’s file lists them`;
  const heads = s.headers.slice(1).filter(Boolean), most = (r: RegExp) => heads.filter((h: string) => r.test(h.trim())).length > heads.length / 2;
  return `Balances, with a column for each ${most(/^\D{0,4}(19|20)\d\d$/) ? 'year' : most(/^([a-z]{3,9}[\s.'-]+\d{2,4}|\d{4}[-/]\d{1,2}|\d{1,2}[-/]\d{4})$/i) ? 'month' : 'date'}`;
}

function Target({ a, accounts, busy, set, sign }: any) {
  const t = a.target, v = t.accountId ? String(t.accountId) : t.skip ? 'skip' : 'new', [name, setName] = useState(t.create?.name ?? a.hint);
  const kind = t.create?.kind ?? accounts.find((x: any) => x.id === t.accountId)?.kind ?? 'checking', c = a.counts;
  return <div className="target"><div><b>{a.hint}</b><small className="muted block">{describe(c)}{a.remembered && ' · same account as last time'}</small></div>
    <div className="row"><select aria-label={`Account for ${a.hint}`} value={v} onChange={(e) => set(e.target.value === 'skip' ? { skip: true } : e.target.value === 'new' ? { create: { name, kind } } : { accountId: +e.target.value })}>
      <option value="new">New account</option><option value="skip">Don’t import</option>{accounts.length > 0 && <optgroup label="Existing">{accounts.map((x: any) => <option key={x.id} value={x.id}>{x.name} ({KINDS[x.kind]})</option>)}</optgroup>}</select>
      {v === 'new' && <><input aria-label="New account name" value={name} maxLength={100} onChange={(e) => setName(e.target.value)} onBlur={() => name.trim() && name !== t.create.name && set({ create: { name: name.trim(), kind } })} /><KindSelect label="Account type" value={kind} onChange={(k) => set({ create: { name: name.trim() || a.hint, kind: k } })} /></>}</div>
    {a.similar.length > 0 && <Notice tone="warn"><b>{a.similar.length === 1 ? `Is this your ${a.similar[0].name} account?` : 'Is this one of your accounts?'}</b> A second account for the same money would count it twice.
      <div className="row ask">{a.similar.map((x: any) => <button key={x.id} disabled={busy} onClick={() => set({ accountId: x.id })}>{a.similar.length === 1 ? `Yes, use ${x.name}` : x.name}</button>)}<button disabled={busy} onClick={() => set({ create: { name: name.trim() || a.hint, kind } })}>No, it’s new</button></div></Notice>}
    {a.warnings.map((w: string) => <Notice key={w} tone="warn">{w}</Notice>)}
    {a.credit && v !== 'skip' && <label className="check"><input type="checkbox" disabled={busy} checked={a.sign === 'normal'} onChange={(e) => sign(e.target.checked ? 'normal' : 'auto')} /> I’m in credit: the bank owes me this balance</label>}
    {a.signReason && v !== 'skip' && <small className="muted">{a.signReason}</small>}{v === 'new' && isDebt(kind) && c.balances > 0 && <small className="muted">Balances are treated as money you owe.</small>}</div>;
}

function Section({ s, picked, many, set }: any) {
  const labels = FIELD_LABELS[s.kind], cols: string[] = s.headers;
  return <div className="section"><div className="row">{many && <label className="check"><input type="checkbox" checked={!s.skipped} onChange={(e) => set({ skip: !e.target.checked })} /> <b>{s.name}</b></label>}
    {!s.skipped && s.editable && <label>Contains <select value={s.kind} onChange={(e) => set({ kind: e.target.value, mapping: undefined })}>{Object.entries(LABEL).map(([k, l]) => <option key={k} value={k}>{l}</option>)}</select></label>}
    {!s.skipped && s.editable && s.dateOrder && s.dateOrder !== 'ymd' && <label>Dates <select value={s.dateOrder} onChange={(e) => set({ dateOrder: e.target.value })}><option value="mdy">Month first</option><option value="dmy">Day first</option></select></label>}
    {!s.skipped && s.positionsDate && <label>As of <input type="date" max={todayIso()} value={s.positionsDate} onChange={(e) => e.target.value && set({ positionsDate: e.target.value })} /></label>}</div>
    {!s.skipped && !s.editable && <p className="muted">{contents(s)}.</p>}
    {!s.skipped && s.remembered && <p className="muted">Using the column choices you made last time.</p>}
    {!s.skipped && s.editable && <><div className="map">{Object.entries(labels).map(([f, l]) => <label key={f}><span>{l}</span><select value={s.mapping[f] ?? ''} onChange={(e) => { if (picked?.kind && picked.kind !== s.kind) return; const m = { ...(picked?.mapping ?? s.mapping) }; if (e.target.value === '') delete m[f]; else m[f] = +e.target.value; set({ kind: s.kind, mapping: m }); }}><option value="">None</option>{cols.map((c, i) => <option key={i} value={i}>{c}</option>)}</select></label>)}</div>
      <div className="scroll"><table className="sample"><thead><tr>{cols.map((c, i) => <th key={i}>{c}</th>)}</tr></thead><tbody>{s.sample.map((r: string[], i: number) => <tr key={i}>{cols.map((_, j) => <td key={j}>{r[j]}</td>)}</tr>)}</tbody></table></div></>}</div>;
}
