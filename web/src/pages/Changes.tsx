import { useState } from 'react';
import { ChangesChart } from '../charts';
import { day, signed, todayIso, useApi } from '../lib';
import { Card, LoadError } from '../ui';

interface Item { label: string; cents: number; account: number | null; since?: string }
interface Part { id: keyof typeof PARTS; cents: number; items: Item[] }
interface Period { id: string; from: string; to: string; cents: number; parts: Part[] }

/** `down` names a part that took away. */
const PARTS = {
  added: { label: 'Money added', down: 'Money spent or taken out', color: 'var(--c3)', note: 'Cash that came in, less what went out, and investments you bought, less what you sold.' },
  debt: { label: 'Debt paid off', down: 'New debt', color: 'var(--c2)', note: 'How much less you owe. The payments came out of your cash, so they lower the money added.' },
  market: { label: 'Market moves', down: 'Market moves', color: 'var(--c1)', note: 'Price changes of what you hold, and house prices for a home that follows them.' },
  unknown: { label: 'Gain or deposit', down: 'Loss or withdrawal', color: 'var(--unsure)', note: 'Only a new total was entered here, so a gain and money you put in look the same, and so do a loss and money you took out. For an investment account, list its holdings and later changes are split.' },
  tracked: { label: 'Newly tracked accounts', down: 'Newly tracked accounts', color: 'var(--line)', note: 'The first balance of an account. You had it before; the app just didn’t know about it.' },
};
const nameOf = (p: Part) => (p.cents < 0 ? PARTS[p.id].down : PARTS[p.id].label);
export const periodName = (p: Period) => (p.id.length === 4 ? p.id : new Date(`${p.id}-15T12:00`).toLocaleDateString('en-US', { month: 'long', year: 'numeric' }));
const tone = (c: number) => (c < 0 ? 'down' : 'up');

const Items = ({ items, from }: { items: Item[]; from: string }) => <ul className="whys">{items.map((x, i) => <li key={i}>
  <span>{x.account ? <a href={`#/account/${x.account}`}>{x.label}</a> : x.label}{x.since && x.since < from && <small className="muted"> since {day(x.since)}</small>}</span><span>{signed(x.cents)}</span></li>)}</ul>;

/** The parts of one period's change. `full` also says what each one means and what's in it. */
export function WhyList({ period, full }: { period: Period; full?: boolean }) {
  return <ul className="why">{period.parts.map((p) => <li key={p.id}>
    <div className="head"><i style={{ background: PARTS[p.id].color }} /><span>{nameOf(p)}{!full && p.id === 'unknown' && <small className="muted block">{p.cents < 0 ? 'A loss, or money you took out.' : 'A gain, or money you put in.'} Only a new total was entered.</small>}</span><b>{signed(p.cents)}</b></div>
    {full && <><p className="muted small">{PARTS[p.id].note}</p><Items items={p.items.slice(0, 6)} from={period.from} />
      {p.items.length > 6 && <details><summary>{p.items.length - 6} more</summary><Items items={p.items.slice(6)} from={period.from} /></details>}</>}
  </li>)}</ul>;
}

export function ChangesPage() {
  const [by, setBy] = useState<'month' | 'year'>('month'), [before, setBefore] = useState<string[]>([]), [picked, setPicked] = useState('');
  const { data, error, reload } = useApi<{ by: string; periods: Period[]; earlier: boolean }>(`/changes?by=${by}${before.length ? `&before=${before.at(-1)}` : ''}`);
  if (error && !data) return <LoadError error={error} retry={reload} />;
  if (!data) return null;
  const { periods } = data, cur = periods.find((p) => p.id === picked) ?? periods.findLast((p) => p.parts.length) ?? periods.at(-1), go = (b: string[]) => { setBefore(b); setPicked(''); };
  // An account's first balance isn't a change, and it would dwarf everything else.
  const bars = periods.map((p) => {
    const parts = p.parts.filter((x) => x.id !== 'tracked').map((x) => ({ label: PARTS[x.id].label, color: PARTS[x.id].color, cents: x.cents }));
    return { id: p.id, title: periodName(p), label: p.id.length === 4 ? p.id : new Date(`${p.id}-15T12:00`).toLocaleDateString('en-US', p.id.endsWith('-01') ? { month: 'short', year: '2-digit' } : { month: 'short' }), net: parts.reduce((s, x) => s + x.cents, 0), parts };
  });
  return (
    <>
      <p><a href="#/">← Overview</a></p>
      <h1 className="page">Why your net worth changed</h1>
      {error && <LoadError error={error} retry={reload} />}
      {!cur ? <Card><p>There are no balances yet. <a href="#/">Add an account on the overview</a>.</p></Card> : <>
        <Card>
          <div className="seg" role="group" aria-label="Group by">{([['month', 'By month'], ['year', 'By year']] as const).map(([v, l]) => <button key={v} aria-pressed={by === v} onClick={() => { setBy(v); go([]); }}>{l}</button>)}</div>
          {bars.some((b) => b.parts.length) ? <ChangesChart bars={bars} on={cur.id} onPick={setPicked} /> : <p className="muted pad">Nothing changed in this time beyond the first balance of each account.</p>}
          {(data.earlier || before.length > 0) && <div className="row end"><button disabled={!data.earlier} onClick={() => go([...before, periods[0].id])}>Earlier</button><button disabled={!before.length} onClick={() => go(before.slice(0, -1))}>Later</button></div>}
        </Card>
        <Card title={`${periodName(cur)}${cur.to === todayIso() ? ' so far' : ''}`} action={<b className={cur.cents ? tone(cur.cents) : ''}>{signed(cur.cents)}</b>}>
          {cur.parts.length ? <WhyList period={cur} full /> : <p className="muted">Nothing changed. No balances or prices were entered.</p>}
        </Card>
        <Card><details className="flat"><summary>How this is worked out</summary><ul>
          <li>A change counts on the day it was entered. If you update an account in March after two months, all of it counts in March.</li>
          <li>Shares you add count as money added, at that day’s price. That includes reinvested dividends and what an employer puts in, because a list of holdings doesn’t say where shares came from.</li>
          <li>Interest and fees in a bank account count as money added or spent.</li>
          <li>Moving money between your accounts cancels out once both are updated.</li>
        </ul></details></Card>
      </>}
    </>
  );
}
