import { useCallback, useState } from 'react';
import { compactMoney, day, money, pct, signed } from './lib';

function useWidth() {
  const [w, setW] = useState(0);
  // A callback, because the chart can first appear after the page does.
  const ref = useCallback((el: HTMLDivElement) => {
    const o = new ResizeObserver(([e]) => setW(e.contentRect.width));
    o.observe(el);
    return () => o.disconnect();
  }, []);
  return [ref, w] as const;
}
function ticks(lo: number, hi: number, n = 4) {
  const raw = (hi - lo || 1) / n, p = 10 ** Math.floor(Math.log10(raw)), step = [1, 2, 2.5, 5, 10].map((m) => m * p).find((s) => s >= raw)!;
  const out = [];
  for (let v = Math.floor(lo / step) * step; v < hi + step; v += step) out.push(v);
  return out;
}

export interface Point { date: string; net: number; assets: number; debts: number }
export type Measure = 'net' | 'assets' | 'debts';
export const MEASURES: Record<Measure, string> = { net: 'Net worth', assets: 'Assets', debts: 'Debts' };
/** One of the three as people say it: what you owe is a plain number. */
export const amount = (p: Pick<Point, Measure>, m: Measure) => (m === 'debts' ? 0 - p.debts : p[m]);
/** `since` is the first day the measure is known. Without one, there is nothing to draw. */
export function NetWorthChart({ points: all, measure, since }: { points: Point[]; measure: Measure; since: string | null }) {
  const points = since === null ? [] : all.filter((p) => p.date >= since), name = MEASURES[measure], order = [measure, ...(Object.keys(MEASURES) as Measure[]).filter((m) => m !== measure)];
  if (!points.length) return <p className="muted pad">Add {measure === 'debts' ? 'a loan, mortgage or credit card' : 'an account'} to see {name.toLowerCase()} over time.</p>;
  if (points.length < 2) return <p className="muted pad">One day of data so far. Import a balance history, or check back after your next update, to see a trend.</p>;
  return <TimeChart names={order.map((m) => MEASURES[m])} points={points.map((p) => ({ date: p.date, cents: order.map((m) => amount(p, m)) }))} />;
}

/** Draws the first of `names` over time. The others show beside it for the day pointed at, and in the table. It takes at least two days. */
export function TimeChart({ names, points }: { names: string[]; points: { date: string; cents: number[] }[] }) {
  const [ref, w] = useWidth(), [at, setAt] = useState<number | null>(null), [table, setTable] = useState(false);
  const h = 260, L = 52, R = 14, T = 14, B = 26;
  const t = (d: string) => Date.parse(d), t0 = t(points[0].date), t1 = t(points.at(-1)!.date);
  const vals = points.map((p) => p.cents[0]), ys = ticks(Math.min(0, ...vals), Math.max(...vals, 0)), y0 = ys[0], y1 = ys.at(-1)!;
  const x = (d: string) => L + ((t(d) - t0) / (t1 - t0)) * (w - L - R), y = (v: number) => T + (1 - (v - y0) / (y1 - y0)) * (h - T - B);
  const line = points.map((p, i) => `${i ? 'L' : 'M'}${x(p.date).toFixed(1)},${y(p.cents[0]).toFixed(1)}`).join('');
  const span = (t1 - t0) / 864e5, nx = Math.max(2, Math.min(7, Math.floor(w / 110), span + 1));
  const xt = span > 800
    ? (() => { const a = new Date(t0).getUTCFullYear() + 1, b = new Date(t1).getUTCFullYear(), s = Math.ceil((b - a + 1) / nx) || 1; return Array.from({ length: Math.floor((b - a) / s) + 1 }, (_, i) => ({ d: `${a + i * s}-01-01`, l: String(a + i * s) })); })()
    : Array.from({ length: nx }, (_, i) => { const d = new Date(t0 + ((t1 - t0) * i) / (nx - 1)).toISOString().slice(0, 10); return { d, l: new Date(d + 'T12:00').toLocaleDateString('en-US', span / (nx - 1) > 31 ? { month: 'short', year: '2-digit' } : { month: 'short', day: 'numeric' }) }; });
  const move = (clientX: number, el: Element) => {
    const px = clientX - el.getBoundingClientRect().left;
    let best = 0;
    points.forEach((p, i) => { if (Math.abs(x(p.date) - px) < Math.abs(x(points[best].date) - px)) best = i; });
    setAt(best);
  };
  const cur = at === null ? null : points[at] ?? null;
  return (
    <div>
      <div ref={ref} className="chart">
        {w > 0 && !table && (
          <svg width={w} height={h} role="img" aria-label={`${names[0]} from ${day(points[0].date)} to ${day(points.at(-1)!.date)}, now ${money(points.at(-1)!.cents[0])}`} tabIndex={0}
            onPointerMove={(e) => move(e.clientX, e.currentTarget)} onPointerDown={(e) => move(e.clientX, e.currentTarget)} onPointerLeave={() => setAt(null)} onBlur={() => setAt(null)}
            onKeyDown={(e) => { const d = e.key === 'ArrowRight' ? 1 : e.key === 'ArrowLeft' ? -1 : 0; if (d) { e.preventDefault(); setAt(Math.max(0, Math.min(points.length - 1, (at ?? points.length - 1) + d))); } }}>
            {ys.map((v) => <g key={v}><line x1={L} x2={w - R} y1={y(v)} y2={y(v)} className={v === 0 ? 'axis' : 'grid'} /><text x={L - 8} y={y(v) + 4} textAnchor="end">{compactMoney(v)}</text></g>)}
            {xt.map((k, i) => <text key={k.d} x={x(k.d)} y={h - 6} textAnchor={span <= 800 && i === 0 ? 'start' : (span <= 800 && i === xt.length - 1) || x(k.d) > w - 20 ? 'end' : 'middle'}>{k.l}</text>)}
            <path d={`${line}L${x(points.at(-1)!.date)},${y(Math.max(0, y0))}L${x(points[0].date)},${y(Math.max(0, y0))}Z`} fill="var(--main)" opacity=".1" />
            <path d={line} fill="none" stroke="var(--main)" strokeWidth="2" strokeLinejoin="round" strokeLinecap="round" />
            {cur && <line x1={x(cur.date)} x2={x(cur.date)} y1={T} y2={h - B} className="axis" />}
            {(() => { const p = cur ?? points.at(-1)!; return <circle cx={x(p.date)} cy={y(p.cents[0])} r="5" fill="var(--main)" stroke="var(--surface)" strokeWidth="2" />; })()}
          </svg>
        )}
        {cur && !table && (
          <div className="tip" style={{ left: Math.min(Math.max(x(cur.date), 90), w - 90) }}>
            <span>{day(cur.date)}</span><b>{names[0]} {money(cur.cents[0])}</b>{names.slice(1).map((n, i) => <span key={n}>{n} {money(cur.cents[i + 1])}</span>)}
          </div>
        )}
        {table && <div className="scroll"><table><thead><tr><th>Date</th>{names.map((n) => <th key={n} className="n">{n}</th>)}</tr></thead><tbody>
          {[...points].reverse().map((p) => <tr key={p.date}><td>{day(p.date)}</td>{p.cents.map((c, i) => <td key={names[i]} className="n">{money(c)}</td>)}</tr>)}</tbody></table></div>}
      </div>
      <button className="link small" onClick={() => setTable(!table)}>{table ? 'Show chart' : 'Show as table'}</button>
    </div>
  );
}

const RANGES = [['1m', '1M'], ['6m', '6M'], ['ytd', 'YTD'], ['1y', '1Y'], ['5y', '5Y'], ['all', 'All']];

/** The time ranges above a chart. */
export const Ranges = ({ value, onChange }: { value: string; onChange: (range: string) => void }) => <div className="seg" role="group" aria-label="Time range">{RANGES.map(([v, l]) => <button key={v} aria-pressed={value === v} onClick={() => onChange(v)}>{l}</button>)}</div>;

const PERIODS: Record<string, string> = { '1m': 'in the past month', '6m': 'in the past 6 months', ytd: 'this year', '1y': 'in the past year', '5y': 'in the past 5 years' };
export interface RangeChange { period: string | null; since: string; cents: number; pct: number | null; added: { name: string; cents: number }[] }
/** How much the figure in the chart changed over the chosen range. Owing less is the good direction. */
export function Change({ name, owed, change: c }: { name?: string; owed: boolean; change: RangeChange | null }) {
  const [open, setOpen] = useState(false);
  if (!c) return null;
  const when = (c.period && PERIODS[c.period]) ?? `since ${day(c.since)}`, size = Math.abs(c.pct ?? 0), flat = Math.abs(c.cents) < 50;
  return (
    <div className="change">
      <p>{name && `${name} `}{flat ? <span className="muted">{name ? 'no change' : 'No change'} {when}</span> : <>
        <b className={(c.cents < 0) === owed ? 'up' : 'down'}><span role="img" aria-label={c.cents < 0 ? 'down' : 'up'}>{c.cents < 0 ? '▼' : '▲'}</span> {money(Math.abs(c.cents))}{c.pct !== null && ` (${size < 0.0005 ? '<0.1%' : pct(size)})`}</b> <span className="muted">{when}</span></>}
        {c.added.length > 0 && <button className="about" aria-expanded={open} aria-label="New accounts in this change" title="New accounts in this change" onClick={() => setOpen(!open)}><i aria-hidden="true">i</i></button>}</p>
      {open && c.added.length > 0 && <div className="muted small"><p>Includes {c.added.length === 1 ? 'an account' : `${c.added.length} accounts`} with no balance before then:</p><ul>{c.added.map((a, i) => <li key={i}><span>{a.name}</span><span>{signed(a.cents)}</span></li>)}</ul></div>}
    </div>
  );
}

export interface Line { label: string; color: string; points: { date: string; v: number }[]; dashed?: boolean }
/** What happened, then where a projection leads. `goals` are dashed lines. `today` puts a dot where the history has got to. */
export function ProjectionChart({ history, lines, goals, note, today }: { history: Line; lines: Line[]; goals: Line[]; note: (date: string) => string | null; today?: boolean }) {
  const [ref, w] = useWidth(), [at, setAt] = useState<string | null>(null);
  const h = 300, L = 56, R = 14, T = 16, B = 26, all = [history, ...lines], pts = all.flatMap((l) => l.points);
  const dates = [...new Set(pts.map((p) => p.date))].sort();
  if (dates.length < 2) return null;
  const top = Math.max(0, ...pts.map((p) => p.v)), shown = goals.filter((g) => g.points.some((p) => p.v <= top * 1.6));
  const t = (d: string) => Date.parse(d), t0 = t(dates[0]), t1 = t(dates.at(-1)!);
  const ys = ticks(Math.min(0, ...pts.map((p) => p.v)), Math.max(top, ...shown.map((g) => Math.min(top * 1.6, Math.max(...g.points.map((p) => p.v)))))), y0 = ys[0], y1 = ys.at(-1)!;
  const x = (d: string) => L + ((t(d) - t0) / (t1 - t0)) * (w - L - R), y = (v: number) => T + (1 - (v - y0) / (y1 - y0)) * (h - T - B);
  const path = (l: Line) => l.points.filter((p) => p.v <= y1).map((p, i) => `${i ? 'L' : 'M'}${x(p.date).toFixed(1)},${y(p.v).toFixed(1)}`).join('');
  // Points are year-ends, so a year's label sits under its last day.
  const a = new Date(t0).getUTCFullYear(), b = +dates.at(-1)!.slice(0, 4), step = Math.max(1, Math.ceil((b - a + 1) / Math.max(2, Math.floor(w / 80))));
  const move = (clientX: number, el: Element) => { const px = clientX - el.getBoundingClientRect().left; setAt(dates.reduce((m, d) => (Math.abs(x(d) - px) < Math.abs(x(m) - px) ? d : m), dates[0])); };
  const here = at === null ? [] : all.flatMap((l) => { const p = l.points.find((q) => q.date === at); return p ? [{ ...l, v: p.v }] : []; });
  const now = today ? history.points.at(-1) : undefined;
  // On the side of the line away from the projection, so the two don't cross the word.
  const above = !!now && now.v > (lines[0]?.points.find((p) => p.date === now.date)?.v ?? Infinity);
  const legend = lines.length > 1 || history.points.length > 1 ? all.filter((l) => l.points.length > 1) : [];
  return (
    <div>
      {legend.length > 1 && <ul className="keys">{legend.map((l) => <li key={l.label}><i style={{ background: l.color }} />{l.label}</li>)}{shown.length > 0 && <li><i className="dash" />{shown.length > 1 ? 'Goals' : 'Goal'}</li>}</ul>}
      <div ref={ref} className="chart">
        {w > 0 && <svg width={w} height={h} role="img" aria-label={`${lines.map((l) => `${l.label} reaches ${money(l.points.at(-1)?.v)} by ${day(l.points.at(-1)?.date ?? null)}`).join('. ')}.`} tabIndex={0}
          onPointerMove={(e) => move(e.clientX, e.currentTarget)} onPointerDown={(e) => move(e.clientX, e.currentTarget)} onPointerLeave={() => setAt(null)} onBlur={() => setAt(null)}
          onKeyDown={(e) => { const d = e.key === 'ArrowRight' ? 1 : e.key === 'ArrowLeft' ? -1 : 0; if (d) { e.preventDefault(); setAt(dates[Math.max(0, Math.min(dates.length - 1, (at ? dates.indexOf(at) : dates.length - 1) + d))]); } }}>
          {ys.map((v) => <g key={v}><line x1={L} x2={w - R} y1={y(v)} y2={y(v)} className={v === 0 ? 'axis' : 'grid'} /><text x={L - 8} y={y(v) + 4} textAnchor="end">{compactMoney(v)}</text></g>)}
          {Array.from({ length: Math.max(0, Math.floor((b - a) / step) + 1) }, (_, i) => a + i * step).map((k) => <text key={k} x={x(`${k}-12-31`)} y={h - 6} textAnchor={k === b ? 'end' : 'middle'}>{k}</text>)}
          {shown.map((g) => { const p = g.points.filter((q) => q.v <= y1); return <g key={g.label}><path d={path(g)} fill="none" stroke="var(--muted)" strokeWidth="1.5" strokeDasharray="5 4" /><text x={x(p[0].date)} y={y(p[0].v) - 6}>{g.label}</text></g>; })}
          {[...lines].reverse().map((l) => <path key={l.label} d={path(l)} fill="none" stroke={l.color} strokeWidth="2" strokeLinejoin="round" strokeLinecap="round" />)}
          {history.points.length > 1 && <path d={path(history)} fill="none" stroke={history.color} strokeWidth="2" strokeLinejoin="round" strokeLinecap="round" />}
          {now && <><circle cx={x(now.date)} cy={y(now.v)} r="5" fill={history.color} stroke="var(--surface)" strokeWidth="2" /><text x={x(now.date) + (above ? 0 : 6)} y={y(now.v) + (above ? -12 : 20)} textAnchor={x(now.date) > w - 60 ? 'end' : above ? 'middle' : 'start'}>Today</text></>}
          {at && <line x1={x(at)} x2={x(at)} y1={T} y2={h - B} className="axis" />}
          {here.map((l) => <circle key={l.label} cx={x(at!)} cy={y(l.v)} r="5" fill={l.color} stroke="var(--surface)" strokeWidth="2" />)}
        </svg>}
        {at && <div className="tip" style={{ left: Math.min(Math.max(x(at), 100), w - 100) }}><span>{day(at)}{note(at) && `, ${note(at)}`}</span>{here.map((l) => <span key={l.label}><i style={{ background: l.color }} /> {l.label} <b>{money(l.v)}</b></span>)}</div>}
      </div>
    </div>
  );
}

export interface Step { date: string; v: number }
/** A year's running balance: flat between events, with a step at each one. `ghost` is the same year at today's prices. */
export function CashChart({ year, steps, ghost, low, cushion }: { year: number; steps: Step[]; ghost: Step[] | null; low: Step; cushion: number }) {
  const [ref, w] = useWidth(), [at, setAt] = useState<string | null>(null);
  const h = 240, L = 56, R = 14, T = 14, B = 26, t0 = Date.parse(`${year}-01-01`), t1 = Date.parse(`${year + 1}-01-01`);
  const vals = [...steps, ...(ghost ?? [])].map((p) => p.v), ys = ticks(Math.min(0, ...vals), Math.max(cushion, ...vals)), y0 = ys[0], y1 = ys.at(-1)!;
  const x = (d: string) => L + ((Date.parse(d) - t0) / (t1 - t0)) * (w - L - R), y = (v: number) => T + (1 - (v - y0) / (y1 - y0)) * (h - T - B);
  const path = (ps: Step[]) => ps.map((p, i) => (i ? `H${x(p.date).toFixed(1)}V${y(p.v).toFixed(1)}` : `M${x(p.date).toFixed(1)},${y(p.v).toFixed(1)}`)).join('') + `H${w - R}`;
  const days = [...new Set(steps.map((p) => p.date))], on = (ps: Step[], d: string) => ps.filter((p) => p.date <= d).at(-1);
  // Between events the balance is the last one before the pointer.
  const move = (clientX: number, el: Element) => { const px = clientX - el.getBoundingClientRect().left; setAt(days.filter((d) => x(d) <= px + 3).at(-1) ?? days[0]); };
  const cur = at && days.includes(at) ? at : null, every = w < 560 ? 2 : 1;
  return (
    <div>
      <div ref={ref} className="chart">
        {w > 0 && <svg width={w} height={h} role="img" aria-label={`Running balance in ${year}, lowest ${money(low.v)} on ${day(low.date)}. The table below has every event.`} tabIndex={0}
          onPointerMove={(e) => move(e.clientX, e.currentTarget)} onPointerDown={(e) => move(e.clientX, e.currentTarget)} onPointerLeave={() => setAt(null)} onBlur={() => setAt(null)}
          onKeyDown={(e) => { const d = e.key === 'ArrowRight' ? 1 : e.key === 'ArrowLeft' ? -1 : 0; if (d) { e.preventDefault(); setAt(days[Math.max(0, Math.min(days.length - 1, (cur ? days.indexOf(cur) : -1) + d))]); } }}>
          {ys.map((v) => <g key={v}><line x1={L} x2={w - R} y1={y(v)} y2={y(v)} className={v === 0 ? 'axis' : 'grid'} /><text x={L - 8} y={y(v) + 4} textAnchor="end">{compactMoney(v)}</text></g>)}
          {Array.from({ length: 12 }, (_, i) => i).filter((i) => i % every === 0).map((i) => { const d = `${year}-${String(i + 1).padStart(2, '0')}-01`; return <text key={i} x={x(d)} y={h - 6}>{new Date(d + 'T12:00').toLocaleDateString('en-US', { month: 'short' })}</text>; })}
          {cushion > 0 && <line x1={L} x2={w - R} y1={y(cushion)} y2={y(cushion)} stroke="var(--muted)" strokeWidth="1.5" strokeDasharray="5 4" />}
          {ghost && <path d={path(ghost)} fill="none" stroke="var(--muted)" strokeWidth="2" opacity=".5" />}
          <defs><linearGradient id="cash-fill" x1="0" x2="0" y1="0" y2="1"><stop offset="0" stopColor="var(--main)" stopOpacity=".32" /><stop offset="1" stopColor="var(--main)" stopOpacity=".02" /></linearGradient></defs>
          <path d={`${path(steps)}V${y(0)}H${x(steps[0].date)}Z`} fill="url(#cash-fill)" />
          <path d={path(steps)} fill="none" stroke="var(--main)" strokeWidth="2" strokeLinejoin="round" />
          {cur && <line x1={x(cur)} x2={x(cur)} y1={T} y2={h - B} className="axis" />}
          <circle cx={x(low.date)} cy={y(low.v)} r="6" fill="var(--c2)" stroke="var(--surface)" strokeWidth="2" />
        </svg>}
        {cur && <div className="tip" style={{ left: Math.min(Math.max(x(cur), 90), w - 90) }}><span>{day(cur)}</span><b>{money(on(steps, cur)!.v)}</b>{ghost && <span>At today’s price {money(on(ghost, cur)?.v)}</span>}</div>}
      </div>
      <ul className="keys"><li><i style={{ background: 'var(--main)' }} />Running balance</li><li><i className="dot" />Lowest point</li>{cushion > 0 && <li><i className="dash" />{money(cushion)} cushion</li>}{ghost && <li><i style={{ background: 'var(--muted)', opacity: 0.5 }} />At today’s price</li>}</ul>
    </div>
  );
}

/** Each year's closing balance as a bar, and its lowest point as a dot. */
export function YearsChart({ years, target }: { years: { year: number; end: number; low: number }[]; target: { name: string; cents: number; year: number } | null }) {
  const [ref, w] = useWidth(), h = 250, L = 56, R = 14, T = 22, B = 26;
  const vals = years.flatMap((q) => [q.end, q.low]), ys = ticks(Math.min(0, ...vals), Math.max(0, target?.cents ?? 0, ...vals)), y0 = ys[0], y1 = ys.at(-1)!;
  const slot = (w - L - R) / years.length, bar = Math.min(76, slot * 0.6), y = (v: number) => T + (1 - (v - y0) / (y1 - y0)) * (h - T - B), ti = years.findIndex((q) => q.year === target?.year);
  return (
    <div>
      <div ref={ref} className="chart">{w > 0 && <svg width={w} height={h} role="img" aria-label={years.map((q) => `${q.year} ends at ${money(q.end)}, lowest ${money(q.low)}`).join('; ')}>
        {ys.map((v) => <g key={v}><line x1={L} x2={w - R} y1={y(v)} y2={y(v)} className={v === 0 ? 'axis' : 'grid'} /><text x={L - 8} y={y(v) + 4} textAnchor="end">{compactMoney(v)}</text></g>)}
        {years.map((q, i) => { const cx = L + slot * (i + 0.5); return <g key={q.year}><rect x={cx - bar / 2} y={y(Math.max(0, q.end))} width={bar} height={Math.abs(y(0) - y(q.end))} rx="3" fill="var(--main)" opacity=".45" /><circle cx={cx} cy={y(q.low)} r="6" fill="var(--c2)" stroke="var(--surface)" strokeWidth="2" /><text x={cx} y={h - 6} textAnchor="middle">{q.year}</text></g>; })}
        {target && ti >= 0 && <g><line x1={L + slot * ti} x2={L + slot * (ti + 1)} y1={y(target.cents)} y2={y(target.cents)} stroke="var(--text)" strokeWidth="1.5" strokeDasharray="5 4" /><text x={L + slot * (ti + 1)} y={y(target.cents) - 6} textAnchor="end">{target.name}, {compactMoney(target.cents)}</text></g>}
      </svg>}</div>
      <ul className="keys"><li><i style={{ background: 'var(--main)', opacity: 0.45, height: 10 }} />End of year</li><li><i className="dot" />Lowest point in the year</li></ul>
    </div>
  );
}

export function SplitBar({ parts }: { parts: { label: string; cents: number; color: string }[] }) {
  const shown = parts.filter((p) => p.cents > 0), total = shown.reduce((s, p) => s + p.cents, 0);
  if (!total) return null;
  return (
    <div>
      <div className="split" aria-hidden="true">{shown.map((p) => <i key={p.label} title={`${p.label} ${money(p.cents)}`} style={{ flexGrow: p.cents / total, background: p.color }} />)}</div>
      <ul className="legend">{shown.map((p) => <li key={p.label}><i style={{ background: p.color }} /><span>{p.label}</span><b>{money(p.cents)}</b><span className="muted">{pct(p.cents / total)}</span></li>)}</ul>
    </div>
  );
}

export function Meter({ value, label }: { value: number; label: string }) {
  return <div className="meter" role="progressbar" aria-label={label} aria-valuenow={Math.round(value * 100)} aria-valuemin={0} aria-valuemax={100}><i style={{ width: `${Math.max(0, Math.min(1, value)) * 100}%` }} /></div>;
}

export interface Slice { key: string; label: string; cents: number }
/** Shares of one total as a ring, largest first. The ten largest are named and any more are added up as "Other". */
export function Donut({ slices, label }: { slices: Slice[]; label: string }) {
  const [on, setOn] = useState<string | null>(null);
  const some = slices.filter((s) => s.cents > 0).sort((a, b) => b.cents - a.cents), total = some.reduce((s, p) => s + p.cents, 0), rest = some.slice(10);
  // The ring ends beside the first slice, and violet (6) is hard to tell from blue (1), so six slices end on green (7).
  const parts = some.slice(0, 10).map((s, i) => ({ ...s, color: `var(--c${some.length === 6 && i === 5 ? 7 : i + 1})` }));
  if (rest.length) parts.push({ key: ' other', label: rest.length > 1 ? `Other (${rest.length})` : rest[0].label, cents: rest.reduce((s, p) => s + p.cents, 0), color: 'var(--muted)' });
  const size = 220, r = 88, around = 2 * Math.PI * r, below = slices.filter((s) => s.cents < 0), cur = parts.find((p) => p.key === on);
  const xy = (len: number) => { const a = (len / around) * 2 * Math.PI; return `${(size / 2 + r * Math.sin(a)).toFixed(3)},${(size / 2 - r * Math.cos(a)).toFixed(3)}`; };
  let start = 0;
  const arcs = parts.map((p) => {
    // The gap shrinks with the slice, so a tiny one still shows.
    const len = (p.cents / total) * around, gap = parts.length > 1 ? Math.min(2, len / 2) : 0.01, a = start + gap / 2, b = start + len - gap / 2;
    start += len;
    return { ...p, d: `M${xy(a)}A${r},${r} 0 ${b - a > around / 2 ? 1 : 0} 1 ${xy(b)}` };
  });
  const hover = (key: string) => ({ onPointerEnter: () => setOn(key), onPointerDown: () => setOn(key), onPointerLeave: () => setOn(null) });
  return (
    <div>
      <div className="donut">
        <svg width={size} height={size} role="img" aria-label={`${label}: ${parts.map((p) => `${p.label} ${pct(p.cents / total)}`).join(', ')}`}>
          {arcs.map((p) => <path key={p.key} d={p.d} fill="none" stroke={p.color} strokeWidth="36" className={cur && cur.key !== p.key ? 'dim' : ''} {...hover(p.key)} />)}
        </svg>
        <div aria-hidden="true"><span>{cur?.label ?? 'Total'}</span><b>{money(cur?.cents ?? total)}</b>{cur && <span>{pct(cur.cents / total)}</span>}</div>
      </div>
      <ul className="legend hover">{parts.map((p) => <li key={p.key} className={cur?.key === p.key ? 'on' : ''} {...hover(p.key)}><i style={{ background: p.color }} /><span>{p.label}</span><b>{money(p.cents)}</b><span className="muted">{pct(p.cents / total)}</span></li>)}</ul>
      {below.length > 0 && <p className="muted small">Leaves out {below.map((s) => `${s.label} (${money(s.cents)})`).join(', ')}, because a share can’t be below zero.</p>}
    </div>
  );
}

export interface Bar { id: string; label: string; title: string; net: number; parts: { label: string; color: string; cents: number }[] }
/** What moved each period: gains stack up from zero, losses down, and a dot marks what's left of the two. Choosing a bar shows its details. */
export function ChangesChart({ bars, on, onPick }: { bars: Bar[]; on: string; onPick: (id: string) => void }) {
  const [ref, w] = useWidth(), [at, setAt] = useState<string | null>(null), [table, setTable] = useState(false);
  const h = 250, L = 56, R = 8, T = 14, B = 26, side = (b: Bar, s: number) => b.parts.reduce((n, p) => n + Math.max(0, p.cents * s), 0);
  const ys = ticks(0 - Math.max(0, ...bars.map((b) => side(b, -1))), Math.max(0, ...bars.map((b) => side(b, 1)))), y0 = ys[0], y1 = ys.at(-1)!;
  const slot = (w - L - R) / bars.length, bw = Math.min(46, slot * 0.62), y = (v: number) => T + (1 - (v - y0) / (y1 - y0)) * (h - T - B), mid = (i: number) => L + slot * (i + 0.5);
  const keys = new Map(bars.flatMap((b) => b.parts.map((p) => [p.label, p.color] as const))), cur = bars.find((b) => b.id === at), every = Math.ceil(44 / (slot || 44));
  const stack = (b: Bar) => {
    let up = 0, down = 0;
    return b.parts.filter((p) => p.cents).map((p) => {
      const a = p.cents > 0 ? up : down, z = a + p.cents;
      if (p.cents > 0) up = z; else down = z;
      const top = y(Math.max(a, z)), tall = y(Math.min(a, z)) - top;
      // A gap between two parts, unless there's no room for one.
      return { ...p, top, tall: tall > 3 ? tall - 2 : Math.max(1, tall) };
    });
  };
  return (
    <div>
      <div ref={ref} className="chart">
        {w > 0 && !table && <svg width={w} height={h} role="group" aria-label="Change in net worth. Choose a bar to see what is behind it." onPointerLeave={() => setAt(null)}>
          {ys.map((v) => <g key={v}><line x1={L} x2={w - R} y1={y(v)} y2={y(v)} className={v === 0 ? 'axis' : 'grid'} /><text x={L - 8} y={y(v) + 4} textAnchor="end">{compactMoney(v)}</text></g>)}
          {bars.map((b, i) => <g key={b.id} className="pickbar" role="button" tabIndex={0} aria-pressed={b.id === on} aria-label={`${b.title}: ${signed(b.net)}`} onClick={() => onPick(b.id)} onPointerEnter={() => setAt(b.id)} onFocus={() => setAt(b.id)} onBlur={() => setAt(null)}
            onKeyDown={(e) => { if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); onPick(b.id); } }}>
            <rect x={L + slot * i} y={T} width={slot} height={h - T} rx="6" className={b.id === on ? 'on' : ''} />
            {stack(b).map((p) => <rect key={p.label} x={mid(i) - bw / 2} y={p.top} width={bw} height={p.tall} rx="2" style={{ fill: p.color }} />)}
            {b.parts.some((p) => p.cents) && <circle cx={mid(i)} cy={y(b.net)} r="4.5" fill="var(--text)" stroke="var(--surface)" strokeWidth="2" />}
            {(bars.length - 1 - i) % every === 0 && <text x={mid(i)} y={h - 8} textAnchor="middle">{b.label}</text>}
          </g>)}
        </svg>}
        {cur && !table && <div className="tip" style={{ left: Math.min(Math.max(mid(bars.indexOf(cur)), 100), w - 100) }}><span>{cur.title}</span><b>{signed(cur.net)}</b>{cur.parts.map((p) => <span key={p.label}><i style={{ background: p.color }} /> {p.label} {signed(p.cents)}</span>)}</div>}
        {table && <div className="scroll"><table><thead><tr><th>Period</th>{[...keys.keys()].map((k) => <th key={k} className="n">{k}</th>)}<th className="n">Total</th></tr></thead><tbody>
          {[...bars].reverse().map((b) => <tr key={b.id}><td><button className="link" onClick={() => onPick(b.id)}>{b.title}</button></td>{[...keys.keys()].map((k) => <td key={k} className="n">{signed(b.parts.find((p) => p.label === k)?.cents ?? 0)}</td>)}<td className="n"><b>{signed(b.net)}</b></td></tr>)}</tbody></table></div>}
      </div>
      {!table && <ul className="keys">{[...keys].map(([k, c]) => <li key={k}><i style={{ background: c, height: 10 }} />{k}</li>)}<li><i className="dot net" />All of it together</li></ul>}
      <button className="link small" onClick={() => setTable(!table)}>{table ? 'Show chart' : 'Show as table'}</button>
    </div>
  );
}
