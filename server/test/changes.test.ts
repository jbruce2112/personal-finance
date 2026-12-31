// Why net worth changed. All numbers are made up.
import { afterEach, beforeEach, expect, it, vi } from 'vitest';
import { buildApp } from '../src/app.js';
import { explain } from '../src/changes.js';
import { openDb, type Db } from '../src/db.js';
import { Valuer } from '../src/valuation.js';

let db: Db, app: ReturnType<typeof buildApp>, headers: Record<string, string>;
const call = async (method: any, url: string, payload?: any) => (await app.inject({ method, url, payload, headers })).json();
const account = async (name: string, kind: string, cents?: number, date?: string): Promise<number> => (await call('POST', '/api/accounts', { name, kind, cents, date })).id;
const balance = (id: number, date: string, cents: number) => call('POST', `/api/accounts/${id}/balances`, { date, cents });
const hold = (id: number, date: string, positions: any[]) => call('PUT', `/api/accounts/${id}/positions`, { date, positions });
const price = (key: string, date: string, p: number) => db.prepare("INSERT INTO prices (key, date, price, source) VALUES (?, ?, ?, 'quote')").run(key, date, p);
const keyOf = (symbol: string) => (db.prepare('SELECT key FROM positions WHERE symbol = ?').get(symbol) as { key: string }).key;
const why = (from: string, to: string) => {
  const v = new Valuer(db), p = explain(v, 'x', from, to);
  expect(p.cents).toBe(v.totals(to).net - v.totals(from).net);
  return Object.fromEntries(p.parts.map((x) => [x.id, x.items.map((i) => [i.label, i.cents])]));
};
beforeEach(async () => {
  vi.useFakeTimers({ now: new Date('2030-04-20T12:00:00'), toFake: ['Date'] });
  db = openDb(':memory:'); app = buildApp({ db });
  headers = { authorization: `Bearer ${(await app.inject({ method: 'POST', url: '/api/setup', payload: { password: 'long enough' } })).json().token}` };
});
afterEach(() => { vi.useRealTimers(); });

it('splits cash, debt and first balances', async () => {
  const bank = await account('Bank', 'checking', 100000, '2030-01-31'), loan = await account('Loan', 'loan', -50000, '2030-01-31');
  await account('Old savings', 'savings', 7000, '2030-02-10');
  await balance(bank, '2030-02-28', 130000); await balance(loan, '2030-02-28', -42000);
  expect(why('2030-01-31', '2030-02-28')).toEqual({ added: [['Bank', 30000]], debt: [['Loan', 8000]], tracked: [['Old savings', 7000]] });
  expect(why('2030-01-01', '2030-01-31')).toEqual({ tracked: [['Bank', 100000], ['Loan', -50000]] });
  expect(why('2030-02-28', '2030-04-20')).toEqual({});
});

it('counts what a loan pays down by itself', async () => {
  const loan = await account('Boat loan', 'loan', -100000, '2030-01-20');
  await call('PUT', `/api/accounts/${loan}/loan`, { loan: { rate: 0.12, payment: 20000, day: 5 } });
  expect(why('2030-01-31', '2030-02-28')).toEqual({ debt: [['Boat loan', 19000]] });
});

it('tells prices from shares bought', async () => {
  const id = await account('Broker', 'brokerage');
  await hold(id, '2030-01-10', [{ symbol: 'AAA', quantity: 10, price: 100 }, { symbol: '', name: 'Cash', quantity: 500 }]);
  price(keyOf('AAA'), '2030-02-05', 110);
  // Two shares bought at 110, half of it from the cash in the account.
  await hold(id, '2030-02-15', [{ symbol: 'AAA', quantity: 12 }, { symbol: '', name: 'Cash', quantity: 390 }]);
  price(keyOf('AAA'), '2030-02-20', 120);
  expect(why('2030-01-31', '2030-02-28')).toEqual({ added: [['Broker', 11000]], market: [['AAA', 10000 + 12000]] });
  // A list that brings a new price for the same shares is the market.
  await hold(id, '2030-03-15', [{ symbol: 'AAA', quantity: 12, price: 90 }, { symbol: '', name: 'Cash', quantity: 390 }]);
  expect(why('2030-02-28', '2030-03-31')).toEqual({ market: [['AAA', -36000]] });
});

it('isn’t fooled by a stock split', async () => {
  const id = await account('Broker', 'brokerage');
  await hold(id, '2030-01-10', [{ symbol: 'AAA', quantity: 10, price: 100 }]);
  db.prepare('INSERT INTO splits VALUES (?, ?, ?)').run(keyOf('AAA'), '2030-02-10', 2);
  price(keyOf('AAA'), '2030-02-10', 55);
  await hold(id, '2030-02-15', [{ symbol: 'AAA', quantity: 20 }]);
  expect(why('2030-01-31', '2030-02-28')).toEqual({ market: [['AAA', 10000]] });
});

it('says it can’t tell when only a total was typed', async () => {
  const id = await account('Fund', 'retirement', 0, '2030-01-05');
  await balance(id, '2030-01-20', 50000);
  await balance(id, '2030-03-10', 58000);
  expect(why('2030-01-10', '2030-01-31')).toEqual({ added: [['Fund', 50000]] });
  expect(why('2030-01-31', '2030-02-28')).toEqual({});
  const p = explain(new Valuer(db), 'x', '2030-02-28', '2030-03-31');
  expect(p.parts).toEqual([{ id: 'unknown', cents: 8000, items: [{ label: 'Fund', cents: 8000, account: id, since: '2030-01-20' }] }]);
  // Going from a total to a list is a change of source, so that jump can't be told apart either.
  await hold(id, '2030-04-01', [{ symbol: 'BBB', quantity: 6, price: 100 }]);
  expect(why('2030-03-31', '2030-04-20')).toEqual({ unknown: [['Fund', 2000]] });
});

it('takes a home’s index as the market, and a typed value as unknown', async () => {
  const id = await account('Cabin', 'property', 10000000, '2030-02-15');
  db.prepare('INSERT INTO house_areas VALUES (?, ?, ?)').run('1', 'Somewhere', JSON.stringify([[2030 * 4, 100], [2030 * 4 + 1, 200]]));
  await call('PUT', `/api/accounts/${id}/area`, { area: '1' });
  const v = new Valuer(db), l = v.accounts[0], moved = v.value(l, '2030-03-31')! - v.value(l, '2030-02-28')!;
  expect(moved).toBeGreaterThan(0);
  expect(why('2030-02-28', '2030-03-31')).toEqual({ market: [['Cabin', moved]] });
  await balance(id, '2030-03-31', 9000000);
  expect(why('2030-02-28', '2030-03-31')).toEqual({ market: [['Cabin', moved]], unknown: [['Cabin', 9000000 - v.value(l, '2030-03-31')!]] });
});

it('pages through months and years, and the overview has the newest change', async () => {
  const id = await account('Bank', 'checking', 1000, '2028-11-15');
  await balance(id, '2030-02-10', 3000);
  await account('House', 'property');
  const m = await call('GET', '/api/changes');
  expect([m.periods.length, m.periods[0].id, m.periods.at(-1), m.earlier]).toEqual([12, '2029-05', { id: '2030-04', from: '2030-03-31', to: '2030-04-20', cents: 0, parts: [] }, true]);
  const old = await call('GET', '/api/changes?before=2029-05');
  expect([old.periods.map((p: any) => p.id), old.earlier]).toEqual([['2028-11', '2028-12', '2029-01', '2029-02', '2029-03', '2029-04'], false]);
  const y = await call('GET', '/api/changes?by=year');
  expect(y.periods.map((p: any) => [p.id, p.from, p.to, p.cents])).toEqual([['2028', '2027-12-31', '2028-12-31', 1000], ['2029', '2028-12-31', '2029-12-31', 0], ['2030', '2029-12-31', '2030-04-20', 2000]]);
  expect((await call('GET', '/api/overview')).why).toMatchObject({ id: '2030-02', cents: 2000 });
  expect((await call('GET', '/api/changes?by=week')).error).toBeTruthy();
});

it('has nothing to say without balances', async () => {
  await account('House', 'property');
  expect(await call('GET', '/api/changes')).toEqual({ by: 'month', periods: [], earlier: false });
  expect((await call('GET', '/api/overview')).why).toBeNull();
});

it('adds up over random histories, and months add up to the year', async () => {
  let seed = 7;
  const r = (n: number) => { seed = (seed * 48271) % 2147483647; return seed % n; }, day = () => `2029-${String(1 + r(12)).padStart(2, '0')}-${String(1 + r(28)).padStart(2, '0')}`;
  const kinds = ['checking', 'brokerage', 'retirement', 'property', 'loan', 'credit_card'];
  for (let i = 0; i < 12; i++) {
    const kind = kinds[i % 6], id = await account(`A${i}`, kind);
    for (let n = 0; n < 6; n++) {
      if (['brokerage', 'retirement'].includes(kind) && r(3)) await hold(id, day(), [{ symbol: 'AAA', quantity: r(50) / 3, price: r(2) ? 50 + r(100) : null }, { symbol: 'BBB', quantity: r(20), price: 7 }, { symbol: 'AAA', quantity: r(5) }]);
      else await balance(id, day(), r(1e6) * (kind === 'loan' || kind === 'credit_card' ? -1 : 1));
      if (!r(2)) db.prepare("INSERT INTO transactions (account_id, date, cents, payee, source) VALUES (?, ?, ?, 'x', 'x')").run(id, day(), r(1e5) - 5e4);
    }
  }
  const year = why('2028-12-31', '2029-12-31'), months = (await call('GET', '/api/changes?before=2030-01')).periods, sum: Record<string, number> = {};
  for (const p of months) { why(p.from, p.to); for (const x of p.parts) sum[x.id] = (sum[x.id] ?? 0) + x.cents; }
  expect(Object.keys(year).length).toBe(5);
  for (const [k, items] of Object.entries(year)) expect(sum[k]).toBe(items.reduce((s: number, i: any) => s + i[1], 0));
});
