import { useRef, useState } from 'react';
import { api, type AppIcon, type Color, COLORS, day, dropKept, ICONS, savedIcon, showColor, showIcon, useApi } from '../lib';
import { Card, Field, Form, LoadError, Notice } from '../ui';

/** This page's own version, set when it was built. */
declare const __VERSION__: string;

export function SettingsPage() {
  const { data, error, reload } = useApi('/settings');
  if (error && !data) return <LoadError error={error} retry={reload} />;
  return data && <>{error && <LoadError error={error} retry={reload} />}<Inner s={data} reload={reload} /></>;
}
function Inner({ s, reload }: any) {
  const [born, setBorn] = useState(s.birthYear ? String(s.birthYear) : ''), [saved, setSaved] = useState(false), [err, setErr] = useState('');
  const quotes = async (on: boolean) => { setErr(''); try { await api('/settings', 'PUT', { quotes: on }); reload(); if (on) await api('/prices/refresh', 'POST', {}); } catch (e) { setErr((e as Error).message); } };
  return (
    <>
      <Colors now={s.color} />
      <Icons />
      <Card title="Birth year"><Form submit="Save" onSubmit={async () => { await api('/settings', 'PUT', { birthYear: born ? Number(born) : null }); setSaved(true); }}>
        <Field label="Year you were born" hint="Optional. The Retirement page works in ages, so it needs this."><input type="number" min={1900} max={new Date().getFullYear()} value={born} onChange={(e) => { setBorn(e.target.value); setSaved(false); }} /></Field>{saved && <Notice tone="good">Saved.</Notice>}</Form></Card>
      <Card title="Automatic prices"><label className="check"><input type="checkbox" checked={s.quotes} onChange={(e) => quotes(e.target.checked)} /> Look up prices every 6 hours</label>
        <p className="muted">This sends the ticker symbols you hold, and nothing else, to Yahoo Finance. Quantities, balances and account names stay on your server. It’s an unofficial source that can stop working; the last known prices are kept if it does.</p>{err && <Notice tone="bad">{err}</Notice>}</Card>
      <Backups />
      {s.plans > 0 && <Card title="Old plans"><p>The Plan page is gone, but your {s.plans === 1 ? 'saved plan is' : `${s.plans} saved plans are`} still in the database.</p><a className="button" href="/api/plans/export" download>Save them to a file</a></Card>}
      <Card title="Session"><button onClick={async () => { await api('/logout', 'POST', {}); dropKept(); location.hash = '/'; dispatchEvent(new Event('signed-out')); }}>Sign out</button></Card>
      <Card title="Version"><p>{__VERSION__}</p>{s.version !== __VERSION__ && <Notice>The server now runs {s.version}. Reload this page to get it here too.</Notice>}</Card>
    </>
  );
}

function Colors({ now }: { now: Color }) {
  const [color, setColor] = useState(now), [err, setErr] = useState('');
  // One at a time, so the answers come in the order of the picks.
  const saved = useRef(now), queue = useRef<Promise<unknown>>(Promise.resolve()), picks = useRef(0);
  const pick = (c: Color) => {
    const mine = ++picks.current;
    setErr(''); setColor(c); showColor(c);
    queue.current = queue.current.then(() => api('/settings', 'PUT', { color: c })).then(() => { saved.current = c; }, (e) => {
      // A later pick decides what's shown.
      if (mine === picks.current) { setColor(saved.current); showColor(saved.current); setErr((e as Error).message); }
    });
  };
  return (
    <Card title="Color">
      <fieldset className="colors"><legend className="sr">Color</legend>{(Object.keys(COLORS) as Color[]).map((c) => <label key={c}>
        <input className="sr" type="radio" name="color" checked={c === color} onChange={() => pick(c)} /><i data-color={c} aria-hidden="true">{c === color && '✓'}</i>{COLORS[c]}</label>)}</fieldset>
      <p className="muted">For buttons, links and charts, here and in the iPhone app. Colors that tell things apart, like the account groups, stay the same.</p>{err && <Notice tone="bad">{err}</Notice>}
    </Card>
  );
}

function Icons() {
  const [icon, setIcon] = useState(savedIcon);
  return (
    <Card title="Icon">
      <fieldset className="colors icons"><legend className="sr">Icon</legend>{(Object.keys(ICONS) as AppIcon[]).map((i) => <label key={i}>
        <input className="sr" type="radio" name="icon" checked={i === icon} onChange={() => { setIcon(i); showIcon(i); }} /><img src={`/icons/${i}.svg`} alt="" width="60" height="60" />{ICONS[i]}</label>)}</fieldset>
      <p className="muted">For this browser’s tab only. The iPhone and Mac apps each have their own choice in their settings.</p>
    </Card>
  );
}

const size = (bytes: number) => (bytes < 1e6 ? `${Math.max(1, Math.round(bytes / 1e3))} KB` : `${(bytes / 1e6).toFixed(1)} MB`);
function Backups() {
  const { data, error, reload } = useApi('/backups');
  return (
    <Card title="Backups" action={<a className="button" href="/api/backup" download>Download a backup now</a>}>
      {error && <LoadError error={error} retry={reload} />}
      {data?.failed && <Notice tone="bad">The last automatic backup didn’t work. The server tries again every 6 hours; its disk may be full, and its log has the reason.</Notice>}
      <p>The server saves a copy of your data every day and before each database upgrade. It keeps the last 14 daily copies and the last 5 from before an upgrade.</p>
      {data?.copies.length > 0 && <details><summary>Saved copies ({data.copies.length}), latest {day(data.copies[0].date)}</summary>
        <ul className="list">{data.copies.map((c: any) => <li key={c.name}><a href={`/api/backups/${c.name}`} download><span><b>{day(c.date)}</b><small className="muted">{c.kind === 'upgrade' ? 'Before an upgrade' : 'Daily'} · {size(c.bytes)}</small></span><span>Download</span></a></li>)}</ul></details>}
      {data && !data.copies.length && !data.failed && <p className="muted">No copies yet.</p>}
      <p className="muted">The copies are on the server’s disk and aren’t encrypted. The README explains how to restore one.</p>
    </Card>
  );
}
