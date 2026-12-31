import type { FastifyInstance } from 'fastify';
import { KINDS, type Db } from './db.js';
import { HttpError } from './http.js';
import { today } from './import/values.js';
import { lastOn, Valuer, type Anchor, type Loaded } from './valuation.js';

/**
 * Why net worth changed.
 * added: cash that came in or went out, and holdings bought or sold.
 * debt: what's owed going down or up. A payment also lowers the cash it came from, so the two add up to nothing.
 * market: prices of holdings, and the house price index a home follows.
 * unknown: a new total typed over an old one, where a deposit and a gain look the same.
 * tracked: the first value of an account. It was there before; the app just didn't know.
 */
const PARTS = ['added', 'debt', 'market', 'unknown', 'tracked'] as const;
type Part = (typeof PARTS)[number];
/** `since`: the day of the total an unknown change started from, which can be long before the period. */
export interface Item { label: string; cents: number; account: number | null; since?: string }
export interface Period { id: string; from: string; to: string; cents: number; parts: { id: Part; cents: number; items: Item[] }[] }

const dayBefore = (d: string) => new Date(Date.parse(d) - 864e5).toISOString().slice(0, 10);
const sums = <T>(rows: T[], key: (r: T) => string, n: (r: T) => number) => rows.reduce((m, r) => m.set(key(r), (m.get(key(r)) ?? 0) + n(r)), new Map<string, number>());

type Add = (part: Part, key: string, item: Item) => void;

/** Holdings move by price until the next list. What the list changes is money added, at that day's prices. */
function investments(v: Valuer, l: Loaded, from: string, to: string, add: Add) {
  const { id, name } = l.account;
  const market = (key: string, label: string, cents: number) => add('market', key, { label, cents, account: null });
  const worth = (a: Anchor, d: string) => v.listed(a, d).rows.map((p) => ({ ...p, cents: v.positionCents(p, d) }));
  const total = (a: Anchor, d: string) => (a.set ? worth(a, d).reduce((s, p) => s + p.cents, 0) : a.cents!);
  const drift = (a: Anchor, d0: string, d1: string) => {
    if (!a.set) return;
    const before = worth(a, d0);
    worth(a, d1).forEach((p, i) => market(p.key, p.symbol || p.name, p.cents - before[i].cents));
  };
  let at = from, i = lastOn(l.anchors, from);
  for (;;) {
    const cur = l.anchors[i], next = l.anchors[i + 1];
    if (!next || next.date > to) return drift(cur, at, to);
    // The last entry of a day is the one that counts.
    i = lastOn(l.anchors, next.date);
    const d = next.date, now = l.anchors[i], old = total(cur, d);
    drift(cur, at, d);
    at = d;
    let change = total(now, d) - old;
    if (cur.set && now.set) {
      const was = worth(cur, d), is = worth(now, d), quantity = sums(is, (p) => p.key, (p) => p.quantity), cents = sums(is, (p) => p.key, (p) => p.cents);
      // A list can bring its own price. What that does to shares already held is the market, not money added.
      for (const p of was) if (p.key !== 'CASH' && quantity.get(p.key)) {
        const moved = Math.round((p.quantity * cents.get(p.key)!) / quantity.get(p.key)!) - p.cents;
        market(p.key, p.symbol || p.name, moved);
        change -= moved;
      }
    }
    // Nothing can't grow, so whatever follows it was put in.
    const known = (cur.set && now.set) || old === 0;
    add(known ? 'added' : 'unknown', String(id), { label: name, cents: change, account: id, ...(!known && { since: cur.date }) });
  }
}

/** A home moves with the index it follows. A value typed over it could be the market, an improvement or a better guess. */
function property(v: Valuer, l: Loaded, from: string, to: string, add: Add) {
  const { id, name } = l.account, first = lastOn(l.anchors, from);
  let index = 0;
  for (let i = Math.max(0, first); i < l.anchors.length && l.anchors[i].date <= to; i++) {
    const a = l.anchors[i], end = l.anchors[i + 1]?.date ?? to;
    index += v.moved(l, a, end < to ? end : to) - v.moved(l, a, a.date > from ? a.date : from);
  }
  add('market', `home ${id}`, { label: name, cents: index, account: id });
  add('unknown', String(id), { label: name, cents: v.value(l, to)! - v.value(l, from)! - index, account: id, since: l.anchors[Math.max(0, first)].date });
}

/** Splits the change between the end of `from` and the end of `to`. The parts always add up to it. */
export function explain(v: Valuer, id: string, from: string, to: string): Period {
  const found = new Map<Part, Map<string, Item>>();
  const add: Add = (part, key, item) => {
    const m = found.get(part) ?? new Map<string, Item>(), old = m.get(key);
    m.set(key, old ? { ...old, label: old.label || item.label, cents: old.cents + item.cents } : { ...item });
    found.set(part, m);
  };
  for (const l of v.accounts) {
    const { id: account, name, kind } = l.account, end = v.value(l, to);
    if (end === null) continue;
    let start = from, before = v.value(l, from);
    if (before === null) {
      start = v.firstDay(l)!;
      before = v.value(l, start)!;
      add('tracked', String(account), { label: name, cents: before, account });
    }
    const group = KINDS[kind];
    if (group === 'investments') investments(v, l, start, to, add);
    else if (group === 'property') property(v, l, start, to, add);
    else add(group === 'debt' ? 'debt' : 'added', String(account), { label: name, cents: end - before, account });
  }
  const parts = PARTS.flatMap((part) => {
    const items = [...(found.get(part)?.values() ?? [])].filter((x) => x.cents).sort((a, b) => Math.abs(b.cents) - Math.abs(a.cents));
    return items.length ? [{ id: part, cents: items.reduce((s, x) => s + x.cents, 0), items }] : [];
  });
  return { id, from, to, cents: parts.reduce((s, p) => s + p.cents, 0), parts };
}

type By = 'month' | 'year';
/** Months or years from the one with the first value to the one `now` is in, newest first. */
function* spans(v: Valuer, by: By, now: string): Generator<[id: string, from: string, to: string]> {
  const first = v.accounts.map((l) => v.firstDay(l)).filter((d) => d !== null).sort()[0];
  if (!first) return;
  const n = by === 'year' ? 4 : 7;
  for (let to = now; to >= first;) {
    const id = to.slice(0, n), from = dayBefore(`${id}${by === 'year' ? '-01' : ''}-01`);
    yield [id, from, to];
    to = from;
  }
}

/** The newest month in which anything changed, so the first days of a month don't show an empty one. */
export function latestChange(v: Valuer, now: string): Period | null {
  let left = 12;
  for (const span of spans(v, 'month', now)) {
    const p = explain(v, ...span);
    if (p.parts.length) return p;
    if (!--left) break;
  }
  return null;
}

const PAGE = 12;

export function changeRoutes(app: FastifyInstance, db: Db) {
  /** Twelve months or years at a time, oldest first. `before` is the id of the one after the last wanted. */
  app.get('/api/changes', async (req) => {
    const { by = 'month', before } = req.query as { by?: string; before?: string };
    if (by !== 'month' && by !== 'year') throw new HttpError(400, 'Choose months or years.');
    const v = new Valuer(db), all = [...spans(v, by, today())].filter(([id]) => !before || id < before);
    return { by, periods: all.slice(0, PAGE).map((s) => explain(v, ...s)).reverse(), earlier: all.length > PAGE };
  });
}
