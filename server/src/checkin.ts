import type { FastifyInstance } from 'fastify';
import { KINDS, type Db, type Kind } from './db.js';
import { body, HttpError } from './http.js';
import { today } from './import/values.js';
import { Valuer, type PositionRow } from './valuation.js';

/**
 * February is the shortest gap between two monthly check-ins. A home or a car changes slowly, so twice a year is enough.
 * A loan that pays itself down is only as recent as its last payment, up to a month ago, and needs nothing in between.
 */
export const dueAfter = (a: { kind: Kind; loan?: unknown }) => (KINDS[a.kind] === 'property' || a.loan ? 180 : 28);
const older = (d: string, days: number) => Date.parse(today()) - Date.parse(d) >= days * 864e5;
/** A loan ends when it reaches 0, so there is nothing left to ask about. A credit card at 0 is usually still in use. */
export const isPaidOff = (a: { kind: Kind; cents: number | null }) => (a.kind === 'loan' || a.kind === 'mortgage') && a.cents === 0;
export const isDue = (a: { kind: Kind; closed: boolean; cents: number | null; asOf: string | null; loan?: unknown }) => !a.closed && !isPaidOff(a) && (!a.asOf || older(a.asOf, dueAfter(a)));

interface Summary { id: number; name: string; kind: Kind; closed: boolean; group: string; cents: number | null; asOf: string | null; due: boolean; hasPositions: boolean }
type Row = Valuer['accounts'][number];

export function checkinRoutes(app: FastifyInstance, db: Db, summarize: (v: Valuer, l: Row, d: string) => Summary, saveRows: (v: Valuer, account: number, rows: PositionRow[]) => void) {
  app.get('/api/checkin', async () => {
    const now = today(), v = new Valuer(db);
    /** The oldest price a value rests on, when it's old enough to matter: nobody would notice it otherwise. */
    const oldPrice = (l: Row) => {
      const dates = (v.positions(l, now)?.rows ?? []).filter((p) => p.key !== 'CASH' && p.quantity).map((p) => v.price(p.key, now)?.date).filter((d) => d !== undefined).sort();
      return dates[0] && older(dates[0], 28) ? dates[0] : null;
    };
    return {
      net: v.totals(now).net,
      accounts: v.accounts.filter((l) => !l.account.closed).map((l) => {
        const { id, name, kind, closed, group, cents, asOf, due, hasPositions } = summarize(v, l, now);
        return { id, name, kind, closed, group, cents, asOf, due, hasPositions, oldPrice: oldPrice(l) };
      }),
    };
  });

  /** Saves everything typed in one go, as of today, or nothing. `same` is for holdings that haven't changed. */
  app.post('/api/checkin', body({
    balances: { type: 'array', maxItems: 500, items: { type: 'object', additionalProperties: false, required: ['id', 'cents'], properties: { id: { type: 'integer' }, cents: { type: 'integer', minimum: -1e14, maximum: 1e14 } } } },
    same: { type: 'array', maxItems: 500, items: { type: 'integer' } },
  }), async (req) => {
    const { balances = [], same = [] } = req.body as { balances?: { id: number; cents: number }[]; same?: number[] }, now = today();
    if (!balances.length && !same.length) throw new HttpError(400, 'Enter at least one balance.');
    return db.transaction(() => {
      const v = new Valuer(db), before = v.totals(now).net;
      const find = (id: number) => {
        const l = v.accounts.find((x) => x.account.id === id);
        if (!l) throw new HttpError(404, 'One of these accounts no longer exists. Reload the page and try again.');
        return l;
      };
      for (const { id, cents } of balances) {
        const l = find(id);
        // A balance would replace the holdings, and the account would stop following their prices.
        if (v.positions(l, now)) throw new HttpError(409, `${l.account.name} is valued from its holdings, so it can’t take a balance here.`);
        db.prepare('INSERT INTO balances (account_id, date, cents) VALUES (?, ?, ?)').run(id, now, cents);
      }
      for (const id of new Set(same)) {
        const l = find(id), held = v.positions(l, now);
        if (!held) throw new HttpError(409, `${l.account.name} no longer has a list of holdings. Reload the page and try again.`);
        saveRows(v, id, held.rows);
      }
      return { saved: new Set([...balances.map((b) => b.id), ...same]).size, before, net: new Valuer(db).totals(now).net };
    })();
  });
}
