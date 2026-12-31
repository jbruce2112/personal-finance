import { isInvestment, KINDS, type Db, type Kind } from './db.js';
import { levelOn, midQuarter, type HousePoints } from './house.js';

export interface Account { id: number; name: string; institution: string; kind: Kind; closed: number; area: string | null }
export interface PositionRow { key: string; symbol: string; name: string; quantity: number; price: number | null; factor: number; cost_cents: number | null }
interface Anchor { date: string; id: number; cents?: number; set?: PositionRow[] }
interface Loaded { account: Account; anchors: Anchor[]; txns: { date: string; cents: number }[]; index: HousePoints | null }

/** Last index with date <= d, or -1. */
function lastOn(a: { date: string }[], d: string): number {
  let lo = 0, hi = a.length;
  while (lo < hi) { const m = (lo + hi) >> 1; if (a[m].date <= d) lo = m + 1; else hi = m; }
  return lo - 1;
}

/**
 * Values accounts on any date.
 *
 * An anchor is something known to be true at the end of a day: a balance, or a full list of holdings.
 * Bank, card and loan accounts move from the anchor by their transactions, in both directions.
 * Investment accounts move by price only; their transactions are kept for reference.
 * A home that follows an area's house price index moves by the index from its latest anchor.
 */
export class Valuer {
  readonly accounts: Loaded[];
  private prices = new Map<string, { date: string; price: number }[]>();
  private splits = new Map<string, { date: string; ratio: number }[]>();

  constructor(db: Db) {
    const anchors = new Map<number, Anchor[]>(), txns = new Map<number, { date: string; cents: number }[]>();
    const push = <T>(m: Map<number, T[]>, k: number, v: T) => { const l = m.get(k); if (l) l.push(v); else m.set(k, [v]); };
    for (const b of db.prepare('SELECT id, account_id, date, cents FROM balances ORDER BY date, id').all() as any[]) push(anchors, b.account_id, { date: b.date, id: b.id, cents: b.cents });
    const rows = new Map<number, PositionRow[]>();
    for (const p of db.prepare('SELECT * FROM positions ORDER BY id').all() as any[]) push(rows, p.set_id, p);
    for (const s of db.prepare('SELECT id, account_id, date FROM position_sets ORDER BY date, id').all() as any[]) push(anchors, s.account_id, { date: s.date, id: s.id, set: rows.get(s.id) ?? [] });
    for (const t of db.prepare('SELECT account_id, date, cents FROM transactions ORDER BY date').all() as any[]) push(txns, t.account_id, t);
    for (const p of db.prepare('SELECT key, date, price FROM prices ORDER BY date, id').all() as any[]) {
      const l = this.prices.get(p.key);
      if (l) l.push(p); else this.prices.set(p.key, [p]);
    }
    for (const s of db.prepare('SELECT key, date, ratio FROM splits ORDER BY date').all() as any[]) push(this.splits as Map<any, any[]>, s.key, s);
    const areas = new Map((db.prepare("SELECT code, points FROM house_areas WHERE code IN (SELECT area FROM accounts WHERE kind = 'property')").all() as { code: string; points: string }[]).map((a) => [a.code, JSON.parse(a.points) as HousePoints]));
    this.accounts = (db.prepare('SELECT id, name, institution, kind, closed, area FROM accounts ORDER BY id').all() as Account[]).map((account) => ({
      account,
      // Stable sort keeps holdings after balances on the same day, so holdings win.
      anchors: (anchors.get(account.id) ?? []).sort((a, b) => (a.date < b.date ? -1 : a.date > b.date ? 1 : 0)),
      txns: isInvestment(account.kind) ? [] : (txns.get(account.id) ?? []),
      index: account.kind === 'property' && account.area ? (areas.get(account.area) ?? null) : null,
    }));
  }

  /** How many shares one share held at the end of `from` has become by the end of `to`. */
  private grown(key: string, from: string, to: string): number {
    let r = 1;
    for (const s of this.splits.get(key) ?? []) if (s.date > from && s.date <= to) r *= s.ratio;
    return r;
  }

  /** The latest price by `d`, per share as shares are on `d`. */
  price(key: string, d: string): { date: string; price: number } | null {
    const l = this.prices.get(key);
    const i = l ? lastOn(l, d) : -1;
    if (i < 0) return null;
    const p = l![i], r = this.grown(key, p.date, d);
    return r === 1 ? p : { date: p.date, price: p.price / r };
  }

  /** The price by `d`, or else the first one after it, per share as shares were on `d`. It doesn't move with the market. */
  priceThen(key: string, d: string): number | null {
    const p = this.price(key, d), first = this.prices.get(key)?.[0];
    return p ? p.price : first ? first.price * this.grown(key, d, first.date) : null;
  }

  positionCents(p: PositionRow, d: string): number {
    const price = p.key === 'CASH' ? 1 : (this.price(p.key, d)?.price ?? p.price ?? 0);
    return Math.round(p.quantity * price * p.factor * 100);
  }

  /** The holdings on `d`: the latest list by then, with any later splits applied. */
  positions(l: Loaded, d: string): { date: string; rows: PositionRow[] } | null {
    const a = l.anchors[lastOn(l.anchors, d)];
    return a?.set ? this.listed(a, d) : null;
  }
  /** The latest list of holdings by `d`, even if a newer balance has replaced its value. */
  lastPositions(l: Loaded, d: string): { date: string; rows: PositionRow[] } | null {
    const a = l.anchors.slice(0, lastOn(l.anchors, d) + 1).findLast((x) => x.set);
    return a ? this.listed(a, d) : null;
  }
  private listed(a: Anchor, d: string): { date: string; rows: PositionRow[] } {
    const set = a.set!;
    return { date: a.date, rows: this.splits.size ? set.map((p) => {
      const r = this.grown(p.key, a.date, d);
      return r === 1 ? p : { ...p, quantity: +(p.quantity * r).toFixed(8), price: p.price === null ? null : p.price / r };
    }) : set };
  }

  /** An entered value, moved by the index since its day. An estimate, so to the dollar. */
  private moved(l: Loaded, a: Anchor, d: string): number {
    const r = l.index ? levelOn(l.index, d) / levelOn(l.index, a.date) : 1;
    return r === 1 ? a.cents! : Math.round((a.cents! * r) / 100) * 100;
  }

  value(l: Loaded, d: string): number | null {
    const { anchors, txns } = l;
    const sum = (after: string, upTo: string) => txns.reduce((s, t) => (t.date > after && t.date <= upTo ? s + t.cents : s), 0);
    const a = anchors[lastOn(anchors, d)];
    if (a) return a.set ? this.positions(l, d)!.rows.reduce((s, p) => s + this.positionCents(p, d), 0) : this.moved(l, a, d) + sum(a.date, d);
    // Without any known balance, transactions only say how it changed, not what it is.
    const first = anchors[0];
    if (first?.cents === undefined || !txns.length || txns[0].date > d) return null;
    return first.cents - sum(d, first.date);
  }

  /** When this account was last known for certain. */
  asOf(l: Loaded): string | null {
    if (!l.anchors.length) return null;
    const a = l.anchors.at(-1)?.date ?? '', t = l.txns.at(-1)?.date ?? '';
    return (a > t ? a : t) || null;
  }

  totals(d: string) {
    let assets = 0, debts = 0, known = 0, investments = 0;
    const byGroup: Record<string, number> = { cash: 0, investments: 0, property: 0, debt: 0 };
    for (const l of this.accounts) {
      const v = this.value(l, d);
      if (v === null) continue;
      known++;
      if (v >= 0) assets += v; else debts += v;
      byGroup[KINDS[l.account.kind]] += v;
    }
    investments = byGroup.investments;
    return { date: d, net: assets + debts, assets, debts, investments, byGroup, known };
  }

  /** Every date on which something changed, thinned to at most `max`, always keeping both ends. */
  changeDates(from: string, to: string, max = 260): string[] {
    const s = new Set<string>();
    for (const l of this.accounts) {
      for (const a of l.anchors) s.add(a.date);
      for (const t of l.txns) s.add(t.date);
      if (l.index && l.anchors.length) for (const [q] of l.index) if (midQuarter(q) > l.anchors[0].date) s.add(midQuarter(q));
    }
    const held = new Set(this.accounts.flatMap((l) => l.anchors.flatMap((a) => (a.set ?? []).map((p) => p.key))));
    for (const [k, l] of this.prices) if (held.has(k)) for (const p of l) s.add(p.date);
    for (const [k, l] of this.splits) if (held.has(k)) for (const p of l) s.add(p.date);
    const first = [...s].sort()[0];
    if (first && first < from) s.add(from);
    s.add(to);
    const all = [...s].filter((d) => d >= from && d <= to).sort();
    if (all.length <= max) return all;
    const step = (all.length - 1) / (max - 1);
    return Array.from({ length: max }, (_, i) => all[Math.round(i * step)]);
  }
}
