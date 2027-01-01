// The monthly check-in. All names and numbers are made up.
import { beforeEach, expect, it } from 'vitest';
import { buildApp } from '../src/app.js';
import { isDue } from '../src/checkin.js';
import { openDb, type Db } from '../src/db.js';
import { today } from '../src/import/values.js';

let db: Db, app: ReturnType<typeof buildApp>, headers: Record<string, string>;
const ago = (d: number) => new Date(Date.parse(today()) - d * 864e5).toISOString().slice(0, 10);
const send = (method: any, url: string, payload?: any) => app.inject({ method, url, payload, headers });
const call = async (method: any, url: string, payload?: any) => (await send(method, url, payload)).json();
const add = async (name: string, kind: string, cents?: number, days = 0): Promise<number> => (await call('POST', '/api/accounts', { name, kind, ...(cents === undefined ? {} : { cents, date: ago(days) }) })).id;
const due = async () => (await call('GET', '/api/checkin')).accounts.filter((a: any) => a.due).map((a: any) => a.name);
beforeEach(async () => {
  db = openDb(':memory:');
  app = buildApp({ db });
  headers = { authorization: `Bearer ${(await app.inject({ method: 'POST', url: '/api/setup', payload: { password: 'long enough' } })).json().token}` };
});

it('asks for balances after 28 days, and for homes and cars after 180', async () => {
  await add('Fresh', 'checking', 100, 27);
  await add('Old', 'savings', 100, 28);
  await add('Empty', 'credit_card');
  await add('Car', 'vehicle', 100, 179);
  await add('Cabin', 'property', 100, 180);
  await call('PATCH', `/api/accounts/${await add('Shut', 'checking', 0, 400)}`, { closed: true });
  expect(await due()).toEqual(['Old', 'Empty', 'Cabin']);
  const { accounts } = await call('GET', '/api/checkin');
  expect(accounts).toHaveLength(5);
  // The iPhone app needs every one of these.
  expect(accounts[0]).toEqual({ id: 1, name: 'Fresh', kind: 'checking', closed: false, group: 'cash', cents: 100, asOf: ago(27), due: false, hasPositions: false, oldPrice: null });
  expect((await call('GET', '/api/overview')).accounts.filter((a: any) => a.due)).toHaveLength(3);
});

it('saves balances and unchanged holdings together, as of today', async () => {
  const bank = await add('Bank', 'checking', 10000, 40), card = await add('Card', 'credit_card', -5000, 40), fund = await add('Fund', 'brokerage');
  await call('PUT', `/api/accounts/${fund}/positions`, { date: ago(40), positions: [{ symbol: 'ACME', quantity: 3, price: 20 }, { symbol: '', name: 'Cash', quantity: 7 }] });
  db.prepare('UPDATE positions SET cost_cents = 4500 WHERE symbol = ?').run('ACME');
  expect(await due()).toEqual(['Bank', 'Card', 'Fund']);
  expect((await call('GET', '/api/checkin')).accounts[2]).toMatchObject({ hasPositions: true, cents: 6700, oldPrice: ago(40) });
  expect(await call('POST', '/api/checkin', { balances: [{ id: bank, cents: 12000 }, { id: card, cents: -4000 }], same: [fund] })).toEqual({ saved: 3, before: 11700, net: 14700 });
  expect(await due()).toEqual([]);
  const a = await call('GET', `/api/accounts/${fund}`);
  expect(a).toMatchObject({ cents: 6700, asOf: today() });
  expect(a.positions.map((p: any) => p.cost_cents)).toEqual([4500, null]);
  // Saying the holdings are the same doesn't make an old price a new one.
  expect((await call('GET', '/api/checkin')).accounts[2].oldPrice).toBe(ago(40));
});

it('saves nothing when one of them can’t be saved', async () => {
  const bank = await add('Bank', 'checking', 10000, 40), fund = await add('Fund', 'brokerage');
  await call('PUT', `/api/accounts/${fund}/positions`, { positions: [{ symbol: 'ACME', quantity: 3, price: 20 }] });
  for (const [body, code] of [
    [{ balances: [{ id: bank, cents: 1 }, { id: fund, cents: 1 }] }, 409], [{ balances: [{ id: bank, cents: 1 }], same: [bank] }, 409],
    [{ balances: [{ id: bank, cents: 1 }, { id: 99, cents: 1 }] }, 404], [{}, 400], [{ balances: [{ id: bank, cents: 1.5 }] }, 400],
  ] as const) expect((await send('POST', '/api/checkin', body)).statusCode).toBe(code);
  expect((await call('GET', `/api/accounts/${bank}`)).cents).toBe(10000);
});

it('leaves a loan alone while it pays itself down', () => {
  const a = { kind: 'mortgage', closed: false, cents: -100, asOf: ago(30) } as const, loan = { rate: 0.05, payment: 190000, day: 1 };
  expect([isDue(a), isDue({ ...a, loan }), isDue({ ...a, loan, asOf: null })]).toEqual([true, false, true]);
});

it('stops asking about a loan that is paid off, but not about a card at 0', async () => {
  const car = await add('Old car loan', 'loan', 0, 400);
  await add('Old mortgage', 'mortgage', 0, 400);
  await add('New loan', 'loan');
  await add('Card', 'credit_card', 0, 40);
  expect(await due()).toEqual(['New loan', 'Card']);
  const paidOff = async () => (await call('GET', '/api/overview')).accounts.filter((a: any) => a.paidOff).map((a: any) => a.name);
  expect(await paidOff()).toEqual(['Old car loan', 'Old mortgage']);
  expect(await call('GET', `/api/accounts/${car}`)).toMatchObject({ paidOff: true, closed: false });
  // Closing it, as both apps do, leaves the rest of the account alone.
  await call('PATCH', `/api/accounts/${car}`, { closed: true });
  expect(await call('GET', `/api/accounts/${car}`)).toMatchObject({ name: 'Old car loan', kind: 'loan', closed: true, cents: 0 });
  // Owing something again brings the question back.
  await call('POST', `/api/accounts/${car}/balances`, { cents: -5000, date: ago(40) });
  await call('DELETE', `/api/balances/${(db.prepare('SELECT id FROM balances WHERE account_id = ? ORDER BY date').get(car) as { id: number }).id}`);
  await call('PATCH', `/api/accounts/${car}`, { closed: false });
  expect(await due()).toEqual(['Old car loan', 'New loan', 'Card']);
});
