import Database from 'better-sqlite3';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { beforeEach, describe, expect, it } from 'vitest';
import { buildApp } from '../src/app.js';
import { openDb, type Db } from '../src/db.js';
import { today } from '../src/import/values.js';
import { plannedOn } from '../src/plans.js';
import { checkGoal, defaultPlan, project, runPlan, type Plan, type Start } from '../src/projection.js';

const start = (accounts: [string, number, [string, number, number][]?][], date = '2025-12-31'): Start => ({
  date, accounts: accounts.map(([kind, cents, h = []], i) => ({ id: i + 1, kind: kind as any, cents, holdings: h.map(([key, quantity, c]) => ({ key, quantity, cents: c })) })),
});
const plan = (p: Partial<Plan>): Plan => ({ ...defaultPlan(2025), endYear: 2028, inflation: 0, transferGrowth: 0, ...p });
const rule = (p: object) => ({ key: 'S:ACME', growth: 0, changes: [], sales: [], tax: 0, ...p });
const nets = (s: Start, p: Partial<Plan>) => project(s, plan(p)).map((r) => r.net);

describe('projection', () => {
  it('grows a balance, then adds the yearly amount', () => {
    expect(nets(start([['retirement', 100000]]), { accounts: { 1: { growth: 0.1, yearly: 1000 } } })).toEqual([100000, 111000, 123100, 136410]);
  });
  it('raises contributions each year and stops when told', () => {
    expect(nets(start([['checking', 0]]), { accounts: { 1: { yearly: 1000 } }, raise: 0.1, saveUntil: 2027 })).toEqual([0, 1000, 2100, 2100]);
  });
  it('counts only what is left of the current year', () => {
    const r = project(start([['checking', 0]], '2025-07-02'), plan({ endYear: 2026, accounts: { 1: { yearly: 36500 } } }));
    expect(r.map((x) => [x.date, x.net])).toEqual([['2025-07-02', 0], ['2025-12-31', 18200], ['2026-12-31', 54700]]);
  });
  it('sells holdings on schedule, taxes the sale and moves the rest to the transfer account', () => {
    const s = start([['brokerage', 100000, [['S:ACME', 10, 90000]]]]);
    const r = project(s, plan({ transferGrowth: 0.1, accounts: { 1: { growth: 0 } }, holdings: [rule({ growth: 1, tax: 0.2, sales: [{ from: 2026, to: 2027, unit: 'shares', amount: 1, increase: 1 }] })] }));
    expect(r[1].holdings[0]).toMatchObject({ price: 180, sold: 1, gross: 18000, tax: 3600, shares: 9, cents: 162000 });
    expect(r[1].transfer).toBe(14400);
    expect(r[2].holdings[0]).toMatchObject({ price: 360, sold: 2, shares: 7 });
    expect(r[2].transfer).toBe(14400 * 1.1 + 57600);
    expect(r[3].holdings[0]).toMatchObject({ sold: 0, shares: 7 });
    expect(r[3].net).toBe(10000 + r[3].transfer + 7 * 72000);
  });
  it('never sells more shares than there are, and combines accounts that hold the same thing', () => {
    const s = start([['brokerage', 20000, [['S:ACME', 2, 20000]]], ['retirement', 10000, [['S:ACME', 1, 10000]]]]);
    const r = project(s, plan({ holdings: [rule({ sales: [{ from: 2026, to: null, unit: 'dollars', amount: 20000, increase: 0 }] })] }));
    expect(r.map((x) => x.holdings[0].shares)).toEqual([3, 1, 0, 0]);
    expect(r.map((x) => x.net)).toEqual([30000, 30000, 30000, 30000]);
  });
  it('follows price changes', () => {
    const r = project(start([['brokerage', 10000, [['S:ACME', 1, 10000]]]]), plan({ holdings: [rule({ growth: 0.1, changes: [{ year: 2027, growth: 0.5, price: 200 }] })] }));
    expect(r.map((x) => Math.round(x.holdings[0].price))).toEqual([100, 110, 200, 300]);
  });
  it('pays a loan off with monthly interest and stops at zero', () => {
    const [, a] = project(start([['mortgage', -10000000]]), plan({ accounts: { 1: { growth: 0.06, yearly: 1200000 } } }));
    expect(a.net).toBe(-9383222);
    expect(nets(start([['loan', -1000]]), { accounts: { 1: { yearly: 1200 } } })).toEqual([-1000, 0, 0, 0]);
  });
  it('takes spending, in the money of the year and before tax, and says when it runs out', () => {
    const r = runPlan(start([['checking', 100000], ['property', 500000]]), plan({ inflation: 0.1, accounts: { 2: { growth: 0 } }, spending: { from: 2026, yearly: 40000, tax: 0.2 } }), []);
    expect(r.rows[1].spent).toBe(55000);
    expect(r.rows.map((x) => x.net)).toEqual([600000, 545000, 500000, 500000]);
    expect(r.runsOut).toBe(2027);
  });
  it('applies one-time amounts and a market drop', () => {
    expect(nets(start([['brokerage', 100000], ['checking', 100000]]), { accounts: { 1: { growth: 0 } }, events: [{ year: 2026, label: 'Repair', cents: -50000 }, { year: 2027, label: 'Gift', cents: 10000 }], drop: { year: 2028, pct: 0.5 } }))
      .toEqual([200000, 150000, 160000, 160000 - 5000 - 37500]);
  });
  it('checks goals in the right year and in today’s money', () => {
    const rows = project(start([['retirement', 100000]]), plan({ inflation: 0.1, accounts: { 1: { growth: 0.21 } } })), g = { id: 1, name: '', basis: 'investments' as const };
    expect(checkGoal({ ...g, cents: 120000, year: 2026, inflate: 0 }, rows)).toMatchObject({ reached: '2026-12-31', margin: 1000 });
    expect(checkGoal({ ...g, cents: 120000, year: 2026, inflate: 1 }, rows)).toMatchObject({ reached: '2027-12-31', margin: -11000 });
    expect(checkGoal({ ...g, cents: 100, year: null, inflate: 0 }, rows)).toMatchObject({ done: true, margin: null });
  });
  it('looks past the end of the plan for a later goal', () => {
    const r = runPlan(start([['checking', 0]]), plan({ endYear: 2026, accounts: { 1: { yearly: 100 } } }), [{ id: 1, name: '', cents: 300, basis: 'net', year: 2029, inflate: 0 }]);
    expect(r.rows).toHaveLength(2);
    expect(r.goals[0]).toMatchObject({ reached: '2028-12-31', margin: 100 });
  });
});

it('reads a tracked plan between its points', () => {
  const p = [{ date: '2025-12-31', net: 0, investments: 0 }, { date: '2026-12-31', net: 36500, investments: 0 }];
  expect(plannedOn(p, '2026-01-10')?.net).toBe(1000);
  expect(plannedOn(p, '2026-12-31')?.net).toBe(36500);
  expect(plannedOn(p, '2027-01-01')).toBeNull();
});

it('upgrades a database from the first version and keeps its goal', () => {
  const dir = mkdtempSync(join(tmpdir(), 'pf-')), f = join(dir, 'a.db');
  try {
    openDb(f).close();
    const old = new Database(f);
    old.exec(`DROP TABLE house_areas; ALTER TABLE accounts DROP COLUMN area; ALTER TABLE accounts DROP COLUMN loan; DROP TABLE cash_events; DROP TABLE cash_checks; DROP TABLE cash_project_items; DROP TABLE cash_projects; DROP TABLE import_shared; DROP TABLE import_signs; DROP TABLE splits; DROP INDEX txn_import; DROP TABLE goals; DROP TABLE scenarios; INSERT INTO settings VALUES ('goal', '{"cents":500000,"basis":"investments"}'); INSERT INTO accounts (name, kind) VALUES ('Mine', 'cash'); PRAGMA user_version = 1`);
    old.close();
    const db = openDb(f);
    expect(db.prepare('SELECT name, cents, basis, year FROM goals').all()).toEqual([{ name: 'My goal', cents: 500000, basis: 'investments', year: null }]);
    expect(db.prepare('SELECT count(*) n FROM accounts').get()).toEqual({ n: 1 });
    db.close();
    openDb(f).close();
  } finally { rmSync(dir, { recursive: true }); }
});

describe('plan API', () => {
  let db: Db, app: ReturnType<typeof buildApp>, auth: Record<string, string>;
  const y = +today().slice(0, 4);
  const call = async (method: any, url: string, payload?: any) => { const r = await app.inject({ method, url, payload, headers: auth }); return { code: r.statusCode, body: r.json() }; };
  beforeEach(async () => {
    db = openDb(':memory:');
    app = buildApp({ db });
    auth = { authorization: `Bearer ${(await app.inject({ method: 'POST', url: '/api/setup', payload: { password: 'long enough' } })).json().token}` };
    const { body: b } = await call('POST', '/api/accounts', { name: '401(k)', kind: 'retirement' });
    await call('PUT', `/api/accounts/${b.id}/positions`, { positions: [{ symbol: 'ACME', quantity: 10, price: 5 }, { symbol: '', name: 'Cash', quantity: 100 }] });
  });

  it('starts every projection from the net worth on the overview', async () => {
    const p = { ...defaultPlan(y), holdings: [rule({ growth: 0.1 })] };
    expect((await call('POST', '/api/plans', { name: 'Base', plan: p })).code).toBe(200);
    const b = (await call('GET', '/api/plan')).body;
    expect(b.scenarios[0].result.rows[0]).toMatchObject({ date: today(), net: (await call('GET', '/api/overview')).body.net, holdings: [{ price: 5, shares: 10 }] });
    expect(b.holdings).toEqual([{ key: 'S:ACME', label: 'ACME', quantity: 10, cents: 5000 }]);
    expect((await call('POST', '/api/plan/try', { plan: p })).body).toEqual(b.scenarios[0].result);
  });
  it('rejects plans that make no sense', async () => {
    const p = defaultPlan(y);
    for (const bad of [{ endYear: 2199 }, { inflation: 9 }, { holdings: [{ key: 'x' }] }, { holdings: [rule({}), rule({})] }, { spending: { from: y, yearly: 1, tax: 1 } }]) expect((await call('POST', '/api/plan/try', { plan: { ...p, ...bad } })).code, JSON.stringify(bad)).toBe(400);
    expect((await call('PATCH', '/api/plans/9', { name: 'x' })).code).toBe(404);
  });
  it('keeps the tracked figures when the plan is edited', async () => {
    const { body: { id } } = await call('POST', '/api/plans', { name: 'Base', plan: defaultPlan(y) });
    await call('PUT', '/api/plan/track', { scenarioId: id });
    const before = (await call('GET', '/api/plan')).body.track;
    expect(before).toMatchObject({ name: 'Base', date: today(), planned: { net: 15000 }, newAccounts: 0 });
    await call('PATCH', `/api/plans/${id}`, { plan: { ...defaultPlan(y), accounts: { 1: { growth: 0.5 } } } });
    await call('POST', '/api/accounts', { name: 'Home', kind: 'property', cents: 100 });
    expect((await call('GET', '/api/plan')).body.track).toEqual({ ...before, newAccounts: 1 });
    await call('PUT', '/api/plan/track', { scenarioId: null });
    expect((await call('GET', '/api/plan')).body.track).toBeNull();
  });
  it('moves plans between copies of the app by account name', async () => {
    await call('POST', '/api/plans', { name: 'Base', plan: { ...defaultPlan(y), accounts: { 1: { growth: 0.05, yearly: 700 } } } });
    const file = (await call('GET', '/api/plans/export')).body;
    file.plans[0].plan.accounts[0].name = '401K';
    file.plans[0].plan.accounts.push({ name: 'Gone', growth: 0 });
    expect((await call('POST', '/api/plans/import', file)).body).toEqual({ ids: [2], missing: ['Gone'] });
    const s = (await call('GET', '/api/plan')).body.scenarios;
    expect(s[1].plan).toEqual(s[0].plan);
  });
  it('edits goals', async () => {
    const g = { name: 'Retire', cents: 5000, basis: 'net', year: y + 5, inflate: true, calc: { spend: 100, tax: 0.2, withdrawal: 0.04, extra: 0 } };
    const { body: { id } } = await call('POST', '/api/goals', g);
    await call('PUT', `/api/goals/${id}`, { ...g, cents: 6000, year: null });
    expect((await call('GET', '/api/plan')).body.goals).toEqual([{ ...g, id, cents: 6000, year: null, inflate: 1 }]);
    expect((await call('POST', '/api/goals', { ...g, year: 1990 })).code).toBe(400);
    await call('DELETE', `/api/goals/${id}`);
    expect((await call('GET', '/api/plan')).body.goals).toEqual([]);
  });
});
