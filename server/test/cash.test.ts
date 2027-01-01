import { mkdtempSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { beforeEach, describe, expect, it } from 'vitest';
import { buildApp } from '../src/app.js';
import { addMonths, runCash, type CashEvent, type CashInput, type CashSettings } from '../src/cash.js';
import { openDb, type Db } from '../src/db.js';
import { today } from '../src/import/values.js';
import { refreshPrices } from '../src/prices.js';

let id = 0;
const ev = (date: string, kind: CashEvent['kind'], cents: number | null, o: Partial<CashEvent> = {}): CashEvent => ({ id: ++id, date, kind, name: kind, cents, key: null, shares: null, keep: null, project_id: null, ...o });
const loan = { name: 'Boat loan', cents: 1000000, date: '2030-01-15', rate: 0.12, payment: 200000, paymentName: 'Boat payment', next: '2030-02-01', number: 3 };
const run = (o: Partial<CashInput>, s: Partial<CashSettings> = {}) => runCash({ settings: { start: { date: '2030-01-01', cents: 1000000 }, cushion: 500000, loan: null, years: {}, ...s }, events: [], checks: [], projects: [], now: '2029-06-01', price: () => 100, ...o });

describe('the cash plan', () => {
  it('keeps a running balance, carries it into the next year and finds the lowest point', () => {
    const r = run({ events: [ev('2030-03-01', 'amount', -700000), ev('2030-06-01', 'amount', 900000), ev('2031-02-01', 'amount', -100000)] });
    expect(r.years.map((y) => [y.year, y.start, y.end, y.saved])).toEqual([[2030, 1000000, 1200000, 900000], [2031, 1200000, 1100000, 0]]);
    expect(r.years[0].low).toMatchObject({ date: '2030-03-01', cents: 300000 });
    expect(r.years[0].under).toEqual({ count: 1, first: '2030-03-01', today: false });
    expect(r.years[1].under).toBeNull();
  });
  it('counts money in before money out on the same day', () => {
    const r = run({ events: [ev('2030-03-01', 'amount', -1100000), ev('2030-03-01', 'amount', 500000)] });
    expect(r.years[0].low.cents).toBe(400000);
  });
  it('takes interest out of each loan payment and stops at payoff', () => {
    const r = run({ events: [ev('2030-02-10', 'extra', 500000), ev('2030-12-01', 'extra', 50000)] }, { loan, start: { date: '2030-01-01', cents: 5000000 } });
    const rows = r.years[0].rows.filter((x) => x.kind === 'scheduled');
    expect(rows[0]).toMatchObject({ name: 'Boat payment #3', interest: 10000, cents: -200000, loan: 810000 });
    // 310,000 is left after the extra payment; two more payments finish it.
    expect(rows.map((x) => x.loan)).toEqual([810000, 113100, 0]);
    expect(rows[2]).toMatchObject({ paysOff: true, cents: -114231 });
    expect(r.payoff).toBe('2030-04-01');
    expect(r.years[0].rows.at(-1)).toMatchObject({ notNeeded: true, cents: 0, loan: 0 });
  });
  it('continues from a real balance, and says how far off the plan was', () => {
    const r = run({ now: '2030-07-01', events: [ev('2030-03-01', 'amount', -900000), ev('2030-08-01', 'amount', -50000)], checks: [{ id: 1, date: '2030-03-01', of: 'fund', cents: 600000 }] });
    expect(r.checks[0]).toMatchObject({ planned: 100000, cents: 600000 });
    expect(r.years[0]).toMatchObject({ end: 550000, saved: 0, low: { cents: 550000 }, ahead: { cents: 550000, date: '2030-08-01' } });
  });
  it('says when today is already below the cushion', () => {
    const events = [ev('2030-02-01', 'amount', -700000), ev('2030-10-01', 'amount', 900000)], now = '2030-06-01';
    expect(run({ now, events }).years[0]).toMatchObject({ ahead: { cents: 300000, date: now }, under: { count: 1, first: now, today: true } });
    // A real balance for today is what counts, not what the plan carried over.
    expect(run({ now, events, checks: [{ id: 1, date: now, of: 'fund', cents: 800000 }] }).years[0]).toMatchObject({ ahead: { cents: 800000 }, under: null });
  });
  it('takes a real loan balance on the day the loan starts', () => {
    const r = run({ now: '2030-07-01', checks: [{ id: 1, date: loan.date, of: 'loan', cents: 100000 }] }, { loan, start: { date: '2030-01-01', cents: 5000000 } });
    expect(r.checks[0]).toMatchObject({ planned: 1000000, cents: 100000 });
    expect(r.payoff).toBe('2030-02-01');
  });
  it('gives a real loan balance a row of its own', () => {
    const own = { loan, start: { date: '2030-01-01', cents: 5000000 } }, events = [ev('2030-02-10', 'amount', -4900000), ev('2030-02-20', 'amount', 4000000)], now = '2030-02-15';
    const plain = run({ now, events }, own), r = run({ now, events, checks: [{ id: 1, date: '2030-02-12', of: 'loan', cents: 700000 }] }, own);
    const rows = r.years[0].rows, i = rows.findIndex((x) => x.kind === 'loan'), was = plain.years[0].rows[i - 1];
    expect(rows.slice(0, i)).toEqual(plain.years[0].rows.slice(0, i));
    expect(rows[i]).toMatchObject({ id: 1, date: '2030-02-12', cents: 0, planned: was.loan, loan: 700000, balance: was.balance });
    expect(rows[i + 1].loan).toBe(700000);
    // The fund is untouched: the same lowest point and the same number of events below the cushion.
    expect(r.years[0]).toMatchObject({ low: plain.years[0].low, ahead: plain.years[0].ahead, under: plain.years[0].under });
  });
  it('prices vests, uses project costs and moves money to a second fund', () => {
    const r = run({ projects: [{ id: 9, name: 'Fence', cents: 300000, done: 0 }], events: [ev('2030-02-01', 'vest', null, { key: 'S:ACME', shares: 10, keep: 0.6 }), ev('2030-03-01', 'project', null, { project_id: 9 }), ev('2030-04-01', 'move', 20000)] });
    expect(r.years[0]).toMatchObject({ end: 740000, sideEnd: 20000, saved: 60000 });
  });
  it('keeps payments on the last day of short months', () => {
    expect([1, 2, 13].map((n) => addMonths('2030-01-31', n))).toEqual(['2030-02-28', '2030-03-31', '2031-02-28']);
  });
});

describe('the cash plan pages', () => {
  let db: Db, app: ReturnType<typeof buildApp>, auth: Record<string, string>;
  const y = +today().slice(0, 4), next = y + 1;
  const call = async (method: any, url: string, payload?: any) => { const r = await app.inject({ method, url, payload, headers: auth }); return { code: r.statusCode, body: r.json() }; };
  beforeEach(async () => {
    db = openDb(':memory:');
    app = buildApp({ db });
    auth = { authorization: `Bearer ${(await app.inject({ method: 'POST', url: '/api/setup', payload: { password: 'long enough' } })).json().token}` };
    await call('PUT', '/api/cash/settings', { start: { date: `${y}-01-01`, cents: 1000000 } });
  });
  it('needs a password and a start', async () => {
    expect((await app.inject({ url: '/api/cash' })).statusCode).toBe(401);
    const fresh = openDb(':memory:'), a = buildApp({ db: fresh }), t = (await a.inject({ method: 'POST', url: '/api/setup', payload: { password: 'long enough' } })).json().token;
    expect((await a.inject({ method: 'POST', url: '/api/cash/events', payload: { date: `${y}-02-01`, kind: 'amount', name: 'Pay', cents: 5 }, headers: { authorization: `Bearer ${t}` } })).statusCode).toBe(409);
  });
  it('drops only the price of future vests', async () => {
    await call('PUT', '/api/cash/price', { symbol: 'acme', price: 50 });
    await call('POST', '/api/cash/events', { date: `${y}-01-01`, kind: 'vest', symbol: 'ACME', shares: 10, keep: 0.5 });
    await call('POST', '/api/cash/events', { date: `${next}-02-01`, kind: 'vest', symbol: 'ACME', shares: 10, keep: 0.5 });
    expect((await call('GET', '/api/cash')).body.years.at(-1).end).toBe(1050000);
    expect((await call('GET', '/api/cash?drop=0.2')).body.years.at(-1).end).toBe(1045000);
  });
  it('previews a change without saving it', async () => {
    const [i] = (await call('POST', '/api/cash/events', { date: `${next}-02-01`, kind: 'amount', name: 'Boat', cents: -800000 })).body.ids;
    const r = (await call('POST', '/api/cash/try', { id: i, event: { date: `${next}-02-01`, kind: 'amount', name: 'Boat', cents: -100000 } })).body;
    expect(r.event.balance).toBe(900000);
    expect(r.years.at(-1)).toMatchObject({ before: { cents: 200000 }, after: { cents: 900000 } });
    expect((await call('GET', '/api/cash')).body.years.at(-1).end).toBe(200000);
  });
  it('moves an event to another day without changing the rest of it', async () => {
    const [i] = (await call('POST', '/api/cash/events', { date: `${next}-01-15`, kind: 'vest', symbol: 'ACME', shares: 10, keep: 0.5 })).body.ids;
    const before = (await call('GET', '/api/cash')).body.events[0];
    expect((await call('PUT', `/api/cash/events/${i}/date`, { date: `${next}-07-15` })).code).toBe(200);
    for (const date of [`${y - 1}-12-31`, `${next}-02-31`]) expect((await call('PUT', `/api/cash/events/${i}/date`, { date })).code).toBe(400);
    expect((await call('PUT', '/api/cash/events/999/date', { date: `${next}-07-15` })).code).toBe(404);
    expect((await call('GET', '/api/cash')).body.events).toEqual([{ ...before, date: `${next}-07-15` }]);
  });
  it('repeats an event monthly, and copies a year without its one-offs', async () => {
    const p = (await call('POST', '/api/cash/projects', { name: 'Fence', cents: 30000 })).body.id;
    expect((await call('POST', '/api/cash/events', { date: `${next}-01-31`, kind: 'amount', name: 'Save', cents: 1000, months: 3 })).body.ids).toHaveLength(3);
    await call('POST', '/api/cash/events', { date: `${next}-05-01`, kind: 'project', projectId: p });
    expect((await call('POST', '/api/cash/events', { date: `${next}-06-01`, kind: 'project', projectId: p })).code).toBe(409);
    expect((await call('POST', '/api/cash/years')).body.year).toBe(next + 1);
    const r = (await call('GET', '/api/cash')).body;
    expect(r.years.at(-1)).toMatchObject({ year: next + 1, start: 973000, end: 976000 });
    await call('DELETE', `/api/cash/projects/${p}`);
    expect((await call('GET', '/api/cash')).body.events).toHaveLength(6);
  });
  it('keeps one real balance a day, and none in the future', async () => {
    for (const cents of [5, 700000]) expect((await call('POST', '/api/cash/checks', { date: today(), of: 'fund', cents })).code).toBe(200);
    const r = (await call('GET', '/api/cash')).body;
    expect(r.checks).toHaveLength(1);
    expect(r.years[0].end).toBe(700000);
    expect((await call('POST', '/api/cash/checks', { date: `${next}-12-01`, of: 'fund', cents: 1 })).code).toBe(400);
    expect((await call('POST', '/api/cash/checks', { date: today(), of: 'loan', cents: 1 })).code).toBe(400);
  });
  it('saves to a file and loads it back, but only replaces a plan when told to', async () => {
    await call('PUT', '/api/cash/price', { symbol: 'ACME', price: 50 });
    const p = (await call('POST', '/api/cash/projects', { name: 'Fence', cents: 30000 })).body.id;
    await call('POST', '/api/cash/events', { date: `${next}-05-01`, kind: 'project', projectId: p });
    await call('POST', '/api/cash/events', { date: `${next}-02-01`, kind: 'vest', symbol: 'ACME', shares: 10, keep: 0.5 });
    await call('PUT', '/api/cash/settings', { loan: { ...loan, date: `${y}-01-15`, next: `${y}-02-01` } });
    await call('POST', '/api/cash/checks', { date: today(), of: 'fund', cents: 700000 });
    const before = (await call('GET', '/api/cash')).body, file = (await call('GET', '/api/cash/export')).body;
    expect((await call('POST', '/api/cash/import', file)).code).toBe(409);
    // A bad row leaves the plan as it was.
    expect((await call('POST', '/api/cash/import', { cashPlan: { ...file.cashPlan, events: [{ date: `${next}-02-31`, kind: 'amount', name: 'x', cents: 1 }] }, replace: true })).code).toBe(400);
    expect((await call('GET', '/api/cash')).body.years).toEqual(before.years);
    expect((await call('POST', '/api/cash/import', { ...file, replace: true })).code).toBe(200);
    expect((await call('GET', '/api/cash')).body.years.map((x: any) => [x.end, x.loanEnd])).toEqual(before.years.map((x: any) => [x.end, x.loanEnd]));
  });
  it('fetches prices for shares that have yet to vest', async () => {
    await call('POST', '/api/cash/events', { date: `${next}-02-01`, kind: 'vest', symbol: 'ACME', shares: 10, keep: 0.5 });
    await refreshPrices(db, async () => ({ currency: 'USD', closes: [{ date: today(), price: 70 }] }));
    expect((await call('GET', '/api/cash')).body.stocks[0].price).toBe(70);
  });
  it('keeps the price of the day for a past vest, however late the stock was listed as held', async () => {
    const start = `${y - 1}-01-01`, vest = `${y - 1}-03-10`;
    await call('PUT', '/api/cash/settings', { start: { date: start, cents: 0 } });
    await call('POST', '/api/cash/events', { date: vest, kind: 'vest', symbol: 'ACME', shares: 10, keep: 0.5 });
    const { id } = (await call('POST', '/api/accounts', { name: 'Broker', kind: 'brokerage' })).body;
    await call('PUT', `/api/accounts/${id}/positions`, { positions: [{ symbol: 'ACME', quantity: 1, price: 70 }] });
    const vested = async () => (await call('GET', '/api/cash')).body.years[0].rows.find((r: any) => r.kind === 'vest').cents;
    for (const price of [70, 90]) {
      // The close before the vest day, as on a weekend.
      await refreshPrices(db, async (_s, from) => { expect(from).toBe(vest); return { currency: 'USD', closes: [{ date: `${y - 1}-03-08`, price: 40 }, { date: today(), price }] }; });
      expect(await vested()).toBe(20000);
    }
  });
  it('adds one year however often it is asked for, and takes the last one off', async () => {
    await call('POST', '/api/cash/events', { date: `${y}-02-01`, kind: 'amount', name: 'Pay', cents: 5 });
    for (let i = 0; i < 2; i++) expect((await call('POST', '/api/cash/years', { year: next })).body.year).toBe(next);
    await call('POST', '/api/cash/years', { year: next + 1 });
    const years = async () => (await call('GET', '/api/cash')).body.years.map((x: any) => x.year);
    expect(await years()).toEqual([y, next, next + 1]);
    expect((await call('DELETE', `/api/cash/years/${next}`)).code).toBe(409);
    for (const last of [next + 1, next]) expect((await call('DELETE', `/api/cash/years/${last}`)).code).toBe(200);
    expect(await years()).toEqual([y]);
    expect((await call('GET', '/api/cash')).body.events).toHaveLength(1);
    expect((await call('DELETE', `/api/cash/years/${y}`)).code).toBe(409);
  });
  it('multiplies vests by a split after they were entered, once', async () => {
    const day = (n: number) => new Date(Date.parse(today()) + n * 864e5).toISOString().slice(0, 10);
    await call('PUT', '/api/cash/settings', { start: { date: `${y - 1}-01-01`, cents: 0 } });
    for (const date of [`${y - 1}-02-01`, `${next}-02-01`]) await call('POST', '/api/cash/events', { date, kind: 'vest', symbol: 'ACME', shares: 10, keep: 1 });
    db.prepare("UPDATE cash_events SET as_of = ?").run(day(-3));
    db.prepare("INSERT INTO splits VALUES ('S:ACME', ?, 3)").run(day(-1));
    const vests = async () => (await call('GET', '/api/cash')).body.events.map((e: any) => [e.date, e.shares]);
    expect(await vests()).toEqual([[`${y - 1}-02-01`, 10], [`${next}-02-01`, 30]]);
    const [, e] = (await call('GET', '/api/cash')).body.events;
    expect(e).not.toHaveProperty('as_of');
    // Saved again as shown, and copied to another year, it's still 30.
    await call('PUT', `/api/cash/events/${e.id}`, { date: e.date, kind: 'vest', symbol: 'ACME', shares: e.shares, keep: 1 });
    await call('POST', '/api/cash/years', { year: next + 1 });
    expect((await vests()).slice(1)).toEqual([[`${next}-02-01`, 30], [`${next + 1}-02-01`, 30]]);
  });
  it('multiplies a past vest copied to a later year by a split in between', async () => {
    await call('PUT', '/api/cash/settings', { start: { date: `${y - 1}-01-01`, cents: 0 } });
    await call('POST', '/api/cash/events', { date: `${y - 1}-02-01`, kind: 'vest', symbol: 'ACME', shares: 10, keep: 1 });
    db.prepare("INSERT INTO splits VALUES ('S:ACME', ?, 3)").run(`${y - 1}-06-01`);
    await call('POST', '/api/cash/years', { year: y });
    const events = (await call('GET', '/api/cash')).body.events;
    expect(events.map((e: any) => e.shares)).toEqual([10, 30]);
  });
  it('upgrades a plan without changing its shares', () => {
    const f = join(mkdtempSync(join(tmpdir(), 'pf-')), 'a.db');
    let old = openDb(f);
    old.exec("DROP TABLE house_areas; ALTER TABLE accounts DROP COLUMN area; ALTER TABLE accounts DROP COLUMN loan; ALTER TABLE cash_events DROP COLUMN as_of; PRAGMA user_version = 5; INSERT INTO cash_events (date, kind, name, key, shares, keep) VALUES ('2030-01-01', 'vest', 'RSU', 'S:ACME', 10, 0.5); INSERT INTO splits VALUES ('S:ACME', '2020-01-01', 2)");
    old.close();
    old = openDb(f);
    expect(old.prepare('SELECT shares, as_of FROM cash_events').get()).toEqual({ shares: 10, as_of: today() });
    old.close();
  });

  describe('following accounts', () => {
    const account = async (name: string, kind: string) => (await call('POST', '/api/accounts', { name, kind })).body.id as number;
    const hold = (id: number, date: string, fund: number) => call('PUT', `/api/accounts/${id}/positions`, { date, positions: [{ symbol: 'ACME', name: '', quantity: 3, price: 50 }, { symbol: 'MMKT', name: 'Money fund', quantity: fund, price: 1 }] });
    const plan = async () => (await call('GET', '/api/cash')).body;
    const follow = (fund: unknown, loan: unknown = null) => call('PUT', '/api/cash/settings', { follow: { fund, loan } });
    const old = `${y - 1}-06-01`, from = `${y - 1}-01-01`, now = today();
    beforeEach(async () => { await call('PUT', '/api/cash/settings', { start: { date: from, cents: 1000000 } }); });

    it('reads the balance from one holding, from its latest list on', async () => {
      const id = await account('Brokerage', 'brokerage');
      await hold(id, `${y - 1}-03-01`, 1); await hold(id, old, 9000);
      await call('POST', '/api/cash/checks', { date: `${y - 1}-02-01`, of: 'fund', cents: 950000 });
      const funds = (await plan()).follow.funds;
      expect(funds.map((f: any) => [f.key, f.label, f.cents])).toEqual([[null, 'Brokerage', 915000], ['S:ACME', 'ACME in Brokerage', 15000], ['S:MMKT', 'MMKT in Brokerage', 900000]]);
      expect((await follow({ accountId: id, key: 'S:MMKT' })).code).toBe(200);
      const r = await plan();
      expect(r.follow.fund).toMatchObject({ since: old, asOf: old, label: 'MMKT in Brokerage' });
      expect(r.checks.map((c: any) => [c.date, c.cents, c.planned, c.from])).toEqual([[`${y - 1}-02-01`, 950000, 1000000, undefined], [old, 900000, 950000, 'MMKT in Brokerage']]);
      expect(r.years[0].rows.at(-1)).toMatchObject({ kind: 'check', from: 'MMKT in Brokerage', balance: 900000 });
      // Selling all of it is a real balance of 0.
      await hold(id, now, 8000);
      expect((await plan()).years.at(-1).end).toBe(800000);
      await call('PUT', `/api/accounts/${id}/positions`, { date: now, positions: [{ symbol: 'ACME', quantity: 3 }] });
      expect((await plan()).years.at(-1).end).toBe(0);
    });
    it('adds no row when the account agrees, and refuses a typed balance', async () => {
      const id = await account('Savings', 'savings');
      await call('POST', `/api/accounts/${id}/balances`, { date: old, cents: 1000050 });
      await follow({ accountId: id, key: null });
      const r = await plan();
      expect(r.checks).toHaveLength(1);
      expect(r.years[0].rows.map((x: any) => x.kind)).toEqual(['initial']);
      expect((await call('POST', '/api/cash/checks', { date: now, of: 'fund', cents: 1 })).code).toBe(409);
      expect((await call('POST', '/api/cash/checks', { date: from, of: 'fund', cents: 1000000 })).code).toBe(200);
    });
    it('keeps what it read when it stops following, and in a file', async () => {
      const id = await account('Savings', 'savings');
      await call('POST', `/api/accounts/${id}/balances`, { date: old, cents: 700000 });
      await follow({ accountId: id, key: null });
      const file = (await call('GET', '/api/cash/export')).body;
      expect(file.cashPlan.checks).toEqual([{ date: old, of: 'fund', cents: 700000 }]);
      expect((await call('POST', '/api/cash/import', { ...file, replace: true })).code).toBe(200);
      expect((await plan()).checks).toMatchObject([{ cents: 700000, from: 'Savings' }]);
      await follow(null);
      const r = await plan();
      expect(r.follow.fund).toBeNull();
      expect(r.checks).toMatchObject([{ date: old, cents: 700000 }]);
      expect(r.checks[0].from).toBeUndefined();
    });
    it('follows a loan account’s balance, rate, payment and day', async () => {
      const id = await account('Boat', 'loan'), card = await account('Card', 'credit_card');
      await call('POST', `/api/accounts/${id}/balances`, { date: old, cents: -900000 });
      await call('PUT', `/api/accounts/${id}/loan`, { loan: { rate: 0, payment: 30000, day: 31 } });
      await call('PUT', '/api/cash/settings', { loan: { ...loan, date: `${y - 1}-05-31`, next: `${y - 1}-06-15`, number: 1 } });
      expect((await follow(null, { accountId: card })).code).toBe(400);
      expect((await follow(null, { accountId: id })).code).toBe(200);
      const rows = (await plan()).years[0].rows.filter((x: any) => x.loan !== null && x.kind !== 'initial');
      expect(rows.slice(0, 3).map((x: any) => [x.kind, x.date, x.cents, x.loan])).toEqual([['loan', old, 0, 900000], ['scheduled', `${y - 1}-06-30`, -30000, 870000], ['scheduled', `${y - 1}-07-31`, -30000, 840000]]);
      const saved = (await call('GET', '/api/cash/export')).body.cashPlan.loan;
      expect(saved).toMatchObject({ rate: 0, payment: 30000, next: `${y - 1}-06-30` });
      expect(saved.day).toBeUndefined();
    });
    it('forgets a deleted account, so a new one doesn’t take its place', async () => {
      const id = await account('Savings', 'savings');
      await call('POST', `/api/accounts/${id}/balances`, { date: old, cents: 700000 });
      await follow({ accountId: id, key: null });
      await call('DELETE', `/api/accounts/${id}`);
      const again = await account('Other', 'savings');
      await call('POST', `/api/accounts/${again}/balances`, { date: old, cents: 5 });
      expect(await plan()).toMatchObject({ checks: [], follow: { fund: null }, settings: { follow: { fund: null } } });
    });
  });
});
