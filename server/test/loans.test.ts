// A loan that lowers its own balance. All numbers are made up.
import { afterEach, beforeEach, expect, it, vi } from 'vitest';
import { buildApp } from '../src/app.js';
import { openDb, type Db } from '../src/db.js';
import { dueDays, outlook, payDown } from '../src/loans.js';
import { Valuer } from '../src/valuation.js';

let db: Db, app: ReturnType<typeof buildApp>, headers: Record<string, string>, id: number;
const call = async (method: any, url: string, payload?: any) => (await app.inject({ method, url, payload, headers })).json();
const owed = (d: string) => { const v = new Valuer(db); return -v.value(v.accounts[0], d)!; };
const terms = { rate: 0.12, payment: 20000, day: 5 };
const set = (loan: unknown = terms) => call('PUT', `/api/accounts/${id}/loan`, { loan });
const txn = (date: string, cents: number) => db.prepare("INSERT INTO transactions (account_id, date, cents, payee, source) VALUES (?, ?, ?, 'x', 'x')").run(id, date, cents);
beforeEach(async () => {
  vi.useFakeTimers({ now: new Date('2030-04-20T12:00:00'), toFake: ['Date'] });
  db = openDb(':memory:'); app = buildApp({ db });
  headers = { authorization: `Bearer ${(await app.inject({ method: 'POST', url: '/api/setup', payload: { password: 'long enough' } })).json().token}` };
  id = (await call('POST', '/api/accounts', { name: 'Boat loan', kind: 'loan', cents: -100000, date: '2030-01-20' })).id;
});
afterEach(() => { vi.useRealTimers(); });

it('keeps the 31st at the end of shorter months, and counts a payment day after the balance only', () => {
  const first = (day: number, after: string, n: number) => { const g = dueDays({ ...terms, day }, after); return Array.from({ length: n }, () => g.next().value); };
  expect(first(31, '2027-12-31', 4)).toEqual(['2028-01-31', '2028-02-29', '2028-03-31', '2028-04-30']);
  expect(first(5, '2030-01-04', 1)).toEqual(['2030-01-05']);
  expect(first(5, '2030-01-05', 1)).toEqual(['2030-02-05']);
  expect(first(30, '2030-02-28', 1)).toEqual(['2030-03-30']);
});

it('takes interest out first and stops at zero', async () => {
  expect(owed('2030-04-20')).toBe(100000);
  expect(await set()).toEqual({ ok: true });
  // 1% a month: 1,000.00 → 810.00 → 618.10 → 424.28
  expect(['2030-01-20', '2030-02-04', '2030-02-05', '2030-03-05', '2030-04-20'].map(owed)).toEqual([100000, 100000, 81000, 61810, 42428]);
  expect(payDown(terms, 100000, '2030-01-20').at(-1)).toEqual({ owed: 0, date: '2030-07-05' });
  expect(outlook(terms, 100000, '2030-01-20')).toEqual({ next: { date: '2030-02-05', interest: 1000, principal: 19000 }, payoff: '2030-07-05' });
  expect(payDown({ ...terms, rate: 0 }, 50000, '2030-01-20', '2030-03-05')).toEqual([{ date: '2030-02-05', owed: 30000 }, { date: '2030-03-05', owed: 10000 }]);
});

it('carries on from a newer balance, and goes back when turned off', async () => {
  await set();
  await call('POST', `/api/accounts/${id}/balances`, { cents: -60000, date: '2030-03-05' });
  expect([owed('2030-03-04'), owed('2030-03-05'), owed('2030-04-20')]).toEqual([81000, 60000, 40600]);
  await set(null);
  expect(owed('2030-04-20')).toBe(60000);
});

it('lets imported transactions stand for the payments they cover', async () => {
  await set();
  txn('2030-02-05', 20000); txn('2030-02-05', -1000);
  expect([owed('2030-02-20'), owed('2030-03-05')]).toEqual([81000, 61810]);
  // March's payment went out three days early, so the 5th isn't paid twice.
  txn('2030-03-02', 20000); txn('2030-03-02', -810);
  expect([owed('2030-03-04'), owed('2030-03-20'), owed('2030-04-05')]).toEqual([61810, 61810, 42428]);
});

it('shows on the overview and the account page, and counts as up to date', async () => {
  await set();
  const a = await call('GET', `/api/accounts/${id}`), o = await call('GET', '/api/overview');
  expect(a).toMatchObject({ cents: -42428, asOf: '2030-04-05', loan: terms, outlook: { next: { date: '2030-05-05', interest: 424, principal: 19576 }, payoff: '2030-07-05' } });
  expect(o.net).toBe(-42428);
  expect(o.series.map((s: any) => [s.date, s.net])).toEqual([['2030-01-20', -100000], ['2030-02-05', -81000], ['2030-03-05', -61810], ['2030-04-05', -42428], ['2030-04-20', -42428]]);
});

it('says nothing more is due once it is paid off', async () => {
  await set(); vi.setSystemTime(new Date('2030-07-10T12:00:00'));
  expect(await call('GET', `/api/accounts/${id}`)).toMatchObject({ cents: 0, asOf: '2030-07-05', outlook: { next: null, payoff: null } });
});

it('refuses terms that make no sense, and is only for loans and mortgages', async () => {
  expect((await set({ ...terms, payment: 1000 })).error).toContain('cover the interest');
  expect((await set({ ...terms, day: 32 })).error).toBeTruthy();
  expect(owed('2030-04-20')).toBe(100000);
  await set();
  await call('PATCH', `/api/accounts/${id}`, { kind: 'credit_card' });
  expect(owed('2030-04-20')).toBe(100000);
  expect((await call('GET', `/api/accounts/${id}`)).loan).toBeNull();
  expect((await set()).error).toContain('Only a loan');
});

it('waits for a balance when there is none', async () => {
  id = (await call('POST', '/api/accounts', { name: 'New loan', kind: 'mortgage' })).id;
  expect(await set()).toEqual({ ok: true });
  expect(await call('GET', `/api/accounts/${id}`)).toMatchObject({ cents: null, asOf: null, outlook: { next: null, payoff: null } });
});
