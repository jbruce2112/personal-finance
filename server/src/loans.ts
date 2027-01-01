import type { FastifyInstance } from 'fastify';
import { addMonths } from './cash.js';
import type { Db } from './db.js';
import { body, HttpError } from './http.js';
import { today } from './import/values.js';
import { Valuer } from './valuation.js';

/** What lowers a loan each month: the yearly rate, the payment without taxes or insurance, and its day of the month. */
export interface LoanTerms { rate: number; payment: number; day: number }
export const amortizes = (kind: string) => kind === 'loan' || kind === 'mortgage';

/** Longer than any loan. It ends the loop when a payment doesn't cover the interest. */
const MONTHS = 1200;

/** The first payment day after `d`. The 31st is the last day of a shorter month, so count from one that has 31. */
const dueDay = (t: LoanTerms, d: string, i: number) => addMonths(`${+d.slice(0, 4) - 1}-12-${String(t.day).padStart(2, '0')}`, +d.slice(5, 7) + i);
export function* dueDays(t: LoanTerms, after: string): Generator<string> {
  for (let i = dueDay(t, after, 0) > after ? 0 : 1, n = 0; n < MONTHS; i++, n++) yield dueDay(t, after, i);
}

/** One payment on what's owed: the month's interest comes out first, and never more is paid than is left. */
export function pay(t: LoanTerms, owed: number) {
  const interest = Math.round((owed * t.rate) / 12);
  return { interest, principal: Math.min(owed, t.payment - interest) };
}

/** The payments on what's `owed` at the end of `from`, with what's left after each, until it's paid off or the day `to`. */
export function payDown(t: LoanTerms, owed: number, from: string, to = '9999'): { date: string; owed: number }[] {
  const out: { date: string; owed: number }[] = [];
  if (owed > 0) for (const date of dueDays(t, from)) {
    if (date > to) break;
    owed -= pay(t, owed).principal;
    out.push({ date, owed });
    if (owed <= 0) break;
  }
  return out;
}

/** What an account page shows: what the next payment does, and the day of the last one if nothing changes. */
export function outlook(t: LoanTerms, owed: number, d: string) {
  if (owed <= 0) return { next: null, payoff: null };
  let next: { date: string; interest: number; principal: number } | null = null;
  for (const date of dueDays(t, d)) {
    const p = pay(t, owed);
    next ??= { date, ...p };
    if (p.principal <= 0) break;
    owed -= p.principal;
    if (owed <= 0) return { next, payoff: date };
  }
  return { next, payoff: null };
}

export function loanRoutes(app: FastifyInstance, db: Db) {
  const terms = { type: ['object', 'null'], additionalProperties: false, required: ['rate', 'payment', 'day'], properties: {
    rate: { type: 'number', minimum: 0, maximum: 1 }, payment: { type: 'integer', minimum: 1, maximum: 1e11 }, day: { type: 'integer', minimum: 1, maximum: 31 } } };
  app.put('/api/accounts/:id/loan', body({ loan: terms }, ['loan']), async (req) => {
    const id = Number((req.params as any).id), { loan } = req.body as { loan: LoanTerms | null };
    const l = Valuer.of(db).accounts.find((x) => x.account.id === id);
    if (!l) throw new HttpError(404, 'That account no longer exists.');
    if (loan) {
      if (!amortizes(l.account.kind)) throw new HttpError(400, 'Only a loan or mortgage can pay itself down.');
      const latest = l.anchors.findLast((a) => a.date <= today())?.cents, owed = latest === undefined ? 0 : -latest;
      if (owed > 0 && pay(loan, owed).principal <= 0) throw new HttpError(400, 'That payment doesn’t cover the interest, so the loan would never go down. Check the rate and the payment.');
    }
    db.prepare('UPDATE accounts SET loan = ? WHERE id = ?').run(loan && JSON.stringify(loan), id);
    return { ok: true };
  });
}
