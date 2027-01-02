import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { gunzipSync } from 'node:zlib';
import { beforeEach, describe, expect, it } from 'vitest';
import { buildApp } from '../src/app.js';
import { openDb, type Db } from '../src/db.js';
import { today } from '../src/import/values.js';
import { parseChart, refreshPrices, type QuoteSource } from '../src/prices.js';
import { Valuer } from '../src/valuation.js';

let db: Db, app: ReturnType<typeof buildApp>, auth: Record<string, string>;
const quote = (o: Record<string, [string, number][]>, currency = 'USD'): QuoteSource => async (s) => {
  if (!o[s]) throw new Error('No data found');
  return { currency, closes: o[s].map(([date, price]) => ({ date, price })) };
};
const call = async (method: any, url: string, payload?: any) => { const r = await app.inject({ method, url, payload, headers: auth }); return { code: r.statusCode, body: r.json() }; };
beforeEach(async () => {
  db = openDb(':memory:');
  app = buildApp({ db, quotes: quote({ ACME: [[today(), 12]] }) });
  const r = await app.inject({ method: 'POST', url: '/api/setup', payload: { password: 'long enough' } });
  auth = { authorization: `Bearer ${r.json().token}` };
});

describe('sign in', () => {
  it('keeps everything behind the password', async () => {
    for (const url of ['/api/overview', '/api/holdings', '/api/backup', '/api/imports', '/api/accounts/1', '//api/overview', '/api/%6fverview']) {
      const r = await app.inject({ url });
      expect([401, 404], url).toContain(r.statusCode);
      expect(r.body).not.toContain('netWorth');
    }
    expect((await app.inject({ method: 'POST', url: '/api/setup', payload: { password: 'another one' } })).statusCode).toBe(409);
    expect((await app.inject({ method: 'POST', url: '/api/login', payload: { password: 'wrong' } })).statusCode).toBe(401);
    const ok = await app.inject({ method: 'POST', url: '/api/login', payload: { password: 'long enough' } });
    expect(ok.headers['set-cookie']).toMatch(/HttpOnly; SameSite=Strict/);
  });
  it('asks for the password on every route that isn’t open, and gives out the web page without it', async () => {
    const webDir = mkdtempSync(join(tmpdir(), 'pf-web-'));
    writeFileSync(join(webDir, 'index.html'), '<title>Finances</title>');
    const web = buildApp({ db, webDir });
    await web.ready();
    const open = ['/api/session', '/api/setup', '/api/login', '/api/health'], path: string[] = [];
    let checked = 0;
    // The route list is a tree, and each line adds to the one it hangs from.
    for (const line of web.printRoutes({ commonPrefix: false }).split('\n')) {
      const m = /^([│ ]*)[├└]── (\S+) \((.+)\)$/.exec(line);
      if (!m) continue;
      const depth = m[1].length / 4, route = (path[depth - 1] ?? '') + m[2];
      path[depth] = route;
      if (route === '*' || open.includes(route)) continue;
      for (const method of m[3].split(', ')) {
        const r = await web.inject({ method: method as 'GET', url: route.replace(/:\w+/g, '1') });
        expect(r.statusCode, `${method} ${route}`).toBe(401);
        checked++;
      }
    }
    expect(checked).toBeGreaterThan(60);
    expect((await web.inject({ url: '/api/session' })).json()).toEqual({ setup: false, authed: false });
    expect((await web.inject({ url: '/api/health' })).statusCode).toBe(200);
    for (const url of ['/', '/index.html', '/retirement']) expect((await web.inject({ url })).body, url).toContain('Finances');
    expect((await web.inject({ url: '/api/nothing' })).statusCode).toBe(404);
    rmSync(webDir, { recursive: true });
  });
  it('asks for the password however the address is written', async () => {
    const db = openDb(':memory:'), webDir = mkdtempSync(join(tmpdir(), 'pf-web-'));
    writeFileSync(join(webDir, 'index.html'), '<title>Finances</title>');
    const app = buildApp({ db, webDir });
    const token = (await app.inject({ method: 'POST', url: '/api/setup', payload: { password: 'long enough' } })).json().token;
    const headers = { authorization: `Bearer ${token}` };
    const add = await app.inject({ method: 'POST', url: '/api/accounts', headers, payload: { name: 'Bank', kind: 'checking', cents: 100 } });
    expect(add.statusCode).toBe(200);
    const prefixes = ['/%61pi', '/a%70i', '/ap%69', '/%61%70%69'];
    const path: string[] = [], open = ['/api/session', '/api/setup', '/api/login', '/api/health'];
    let checked = 0;
    for (const line of app.printRoutes({ commonPrefix: false }).split('\n')) {
      const m = /^([│ ]*)[├└]── (\S+) \((.+)\)$/.exec(line);
      if (!m) continue;
      const depth = m[1].length / 4, route = (path[depth - 1] ?? '') + m[2];
      path[depth] = route;
      if (route === '*' || open.includes(route)) continue;
      for (const method of m[3].split(', ')) for (const prefix of prefixes) {
        const url = route.replace(/^\/api/, prefix).replace(/:\w+/g, '1');
        const r = await app.inject({ method: method as 'GET', url });
        expect(r.statusCode, `${method} ${url}`).toBe(401);
        checked++;
      }
    }
    expect(checked).toBeGreaterThan(240);
    // Nothing was changed, and signed in the same addresses still work.
    expect(db.prepare('SELECT count(*) n FROM accounts').get()).toEqual({ n: 1 });
    expect((await app.inject({ url: '/%61pi/overview', headers })).statusCode).toBe(200);
    expect((await app.inject({ url: '/%61pi/health' })).statusCode).toBe(200);
    const s = await app.inject({ url: '/%61pi/session' });
    expect(s.headers['cache-control']).toBe('no-store');
    for (const url of ['/', '/index.html', '/retirement']) expect((await app.inject({ url })).body, url).toContain('Finances');
    rmSync(webDir, { recursive: true });
  });
  it('slows down guessing', async () => {
    for (let i = 0; i < 8; i++) await app.inject({ method: 'POST', url: '/api/login', payload: { password: 'x' } });
    expect((await app.inject({ method: 'POST', url: '/api/login', payload: { password: 'long enough' } })).statusCode).toBe(429);
  });
});

describe('net worth', () => {
  it('adds assets, and subtracts debts', async () => {
    const lastYear = `${+today().slice(0, 4) - 1}-12-31`;
    await call('POST', '/api/accounts', { name: 'House', kind: 'property', cents: 50000000, date: lastYear });
    await call('POST', '/api/accounts', { name: 'Loan', kind: 'mortgage', cents: -30000000, date: lastYear });
    const { body: b } = await call('POST', '/api/accounts', { name: 'Broker', kind: 'brokerage' });
    expect((await call('PUT', `/api/accounts/${b.id}/positions`, { positions: [{ symbol: 'acme', quantity: 10, price: 5 }, { symbol: '', name: 'Cash', quantity: 100 }] })).code).toBe(200);
    const o = (await call('GET', '/api/overview?range=all')).body;
    expect(o).toMatchObject({ net: 20015000, assets: 50015000, debts: -30000000, goals: [] });
    expect(o.series[0]).toMatchObject({ date: lastYear, net: 20000000 });
    expect(o.series.at(-1).date).toBe(today());
    expect(o.changes.find((c: any) => c.label === 'This year')).toMatchObject({ cents: 15000, newAccounts: 1 });
  });
  it('lists a closed account only in time ranges where it had a balance', async () => {
    const ago = (days: number) => new Date(Date.parse(today()) - days * 864e5).toISOString().slice(0, 10);
    const add = async (name: string, kind: string, balances: [number, number][]) => {
      const { id } = (await call('POST', '/api/accounts', { name, kind })).body;
      for (const [days, cents] of balances) await call('POST', `/api/accounts/${id}/balances`, { date: ago(days), cents });
      return id;
    };
    await add('Bank', 'checking', [[3000, 500000], [10, 600000]]);
    const car = await add('Car', 'loan', [[2000, -900000], [1000, -400000], [500, 0]]);
    const never = await add('Never used', 'savings', []);
    for (const id of [car, never]) await call('PATCH', `/api/accounts/${id}`, { closed: true });
    const get = async (range: string) => (await call('GET', `/api/overview?range=${range}`)).body, names = (o: any) => o.accounts.filter((a: any) => a.inRange).map((a: any) => a.name);
    expect(names(await get('1y'))).toEqual(['Bank']);
    expect(names(await get('5y'))).toEqual(['Bank', 'Car']);
    const all = await get('all');
    expect(names(all)).toEqual(['Bank', 'Car', 'Never used']);
    // Its history stays in the totals, and nothing is claimed about debts from before it.
    expect(all.series.find((p: any) => p.date === ago(1000)).debts).toBe(-400000);
    expect(all.since).toEqual({ assets: ago(3000), debts: ago(2000) });
    // Paid off inside the range by a transaction: the balance at its start counts.
    const old = await add('Old card', 'credit_card', [[700, -5000]]);
    db.prepare("INSERT INTO transactions (account_id, date, cents, payee, source) VALUES (?, ?, 5000, 'Payment', 'test')").run(old, ago(300));
    await call('PATCH', `/api/accounts/${old}`, { closed: true });
    expect(names(await get('1y'))).toEqual(['Bank', 'Old card']);
    expect(names(await get('1m'))).toEqual(['Bank']);
  });
  it('has no debts to show until there is one', async () => {
    await call('POST', '/api/accounts', { name: 'Bank', kind: 'checking', cents: 100 });
    expect((await call('GET', '/api/overview')).body.since).toEqual({ assets: today(), debts: null });
  });
  it('does not call a year-old figure "1 month"', async () => {
    await call('POST', '/api/accounts', { name: 'Old', kind: 'savings', cents: 100, date: '2020-12-31' });
    expect((await call('GET', '/api/overview')).body.changes).toEqual([]);
  });
  it('says what each time range changed, and names new accounts', async () => {
    const ago = (days: number) => new Date(Date.parse(today()) - days * 864e5).toISOString().slice(0, 10);
    const add = async (name: string, kind: string, balances: [number, number][]) => {
      const { id } = (await call('POST', '/api/accounts', { name, kind })).body;
      for (const [days, cents] of balances) await call('POST', `/api/accounts/${id}/balances`, { date: ago(days), cents });
    };
    const get = async (range: string) => (await call('GET', `/api/overview?range=${range}`)).body.change;
    expect(await get('1y')).toEqual({ net: null, assets: null, debts: null });
    await add('Bank', 'checking', [[800, 100000], [370, 200000], [5, 250000]]);
    await add('Loan', 'loan', [[370, -80000], [5, -60000]]);
    await add('Card', 'credit_card', [[3, -10000]]);
    const year = await get('1y');
    expect(year.net).toMatchObject({ period: '1y', cents: 60000, pct: 0.5, added: [{ name: 'Card', cents: -10000 }] });
    expect(year.assets).toMatchObject({ cents: 50000, pct: 0.25, added: [] });
    // Owing less is a minus, and the new card adds to it.
    expect(year.debts).toMatchObject({ cents: -10000, pct: -0.125, added: [{ name: 'Card', cents: 10000 }] });
    // Nothing was entered around a month ago, so it says which day it compares with.
    expect((await get('1m')).net).toMatchObject({ period: null, since: ago(370), cents: 60000 });
    const all = await get('all');
    expect(all.net).toMatchObject({ period: null, since: ago(800), cents: 80000 });
    // Debts start at the first known one.
    expect(all.debts).toMatchObject({ period: null, since: ago(370), cents: -10000 });
  });
  it('shows one account over time', async () => {
    const ago = (days: number) => new Date(Date.parse(today()) - days * 864e5).toISOString().slice(0, 10);
    const add = async (name: string, kind: string, balances: [number, number][]) => {
      const { id } = (await call('POST', '/api/accounts', { name, kind })).body;
      for (const [days, cents] of balances) await call('POST', `/api/accounts/${id}/balances`, { date: ago(days), cents });
      return id;
    };
    const chart = async (id: number, range = '') => (await call('GET', `/api/accounts/${id}?range=${range}`)).body.chart;
    const list = (id: number, days: number, quantity: number, price: number) => call('PUT', `/api/accounts/${id}/positions`, { date: ago(days), positions: [{ symbol: 'acme', quantity, price }] });
    // One balance draws no line, and neither does none. Two do, even when they're the same.
    expect(await chart(await add('Empty', 'savings', []))).toBeNull();
    expect(await chart(await add('New', 'savings', [[0, 100]]))).toBeNull();
    const one = await add('One', 'savings', [[40, 100]]);
    expect(await chart(one)).toBeNull();
    await call('POST', `/api/accounts/${one}/balances`, { cents: 100 });
    expect((await chart(one)).points).toEqual([{ date: ago(40), cents: 100 }, { date: today(), cents: 100 }]);

    // Other accounts' days stay out of it.
    const loan = await add('Loan', 'loan', [[1000, -90000], [370, -80000], [5, -60000]]);
    expect(await chart(loan)).toMatchObject({ range: '1y', change: { period: '1y', cents: -20000, pct: -0.25, added: [] } });
    expect((await chart(loan, 'all')).points).toEqual([{ date: ago(1000), cents: -90000 }, { date: ago(370), cents: -80000 }, { date: ago(5), cents: -60000 }, { date: today(), cents: -60000 }]);
    expect((await chart(loan, '1m')).change).toMatchObject({ period: null, since: ago(370), cents: -20000 });
    // Nothing happened in the past year, so it opens on all of it.
    const old = await add('Old loan', 'loan', [[2000, -900000], [900, 0]]);
    expect(await chart(old)).toMatchObject({ range: 'all', change: { since: ago(2000), cents: -900000, pct: -1 } });
    expect((await chart(old, '1y')).change).toMatchObject({ cents: 0, pct: null });

    // An investment moves with its price, but prices from before it was held aren't part of its story.
    const { id: broker } = (await call('POST', '/api/accounts', { name: 'Broker', kind: 'brokerage' })).body;
    db.prepare("INSERT INTO prices (key, date, price, source) VALUES ('S:ACME', ?, 3, 'test')").run(ago(700));
    await list(broker, 100, 10, 5);
    db.prepare("INSERT INTO prices (key, date, price, source) VALUES ('S:ACME', ?, 8, 'test')").run(ago(50));
    expect(await chart(broker)).toMatchObject({ points: [{ date: ago(100), cents: 5000 }, { date: ago(50), cents: 8000 }, { date: today(), cents: 8000 }], change: { period: null, since: ago(100), pct: 0.6 } });
  });
  it('rejects bad input', async () => {
    expect((await call('POST', '/api/accounts', { name: 'x', kind: 'nope' })).code).toBe(400);
    expect((await call('POST', '/api/accounts', { name: 'x', kind: 'cash', cents: 1, date: '2999-01-01' })).code).toBe(400);
    expect((await call('GET', '/api/accounts/99')).code).toBe(404);
  });
});

it('gives the value of each investment account beside the holdings', async () => {
  const add = async (name: string, kind: string, cents?: number) => (await call('POST', '/api/accounts', { name, kind, ...(cents !== undefined && { cents, date: '2026-01-02' }) })).body.id;
  const a = await add('Broker', 'brokerage');
  await call('PUT', `/api/accounts/${a}/positions`, { positions: [{ symbol: 'ACME', quantity: 10, price: 5 }, { symbol: '', name: 'Cash', quantity: 30 }] });
  await add('Old plan', 'retirement', 90000);
  await add('Empty', 'hsa');
  await add('Checking', 'checking', 5000);
  const { body } = await call('GET', '/api/holdings');
  expect(body.accounts.map((x: any) => [x.name, x.cents])).toEqual([['Old plan', 90000], ['Broker', 8000]]);
  expect(body.accounts.reduce((n: number, x: any) => n + x.cents, 0)).toBe(body.holdings.reduce((n: number, h: any) => n + h.cents, 0) + body.unlistedCents);
});

describe('prices', () => {
  const hold = (positions: any[], kind = 'brokerage') => call('POST', '/api/accounts', { name: kind, kind }).then((r) => call('PUT', `/api/accounts/${r.body.id}/positions`, { positions, date: '2026-01-02' }));
  const net = () => new Valuer(db).totals(today()).net;
  it('makes no request until turned on', async () => {
    expect((await call('POST', '/api/prices/refresh')).code).toBe(409);
  });
  it('updates value, including history, without touching quantities', async () => {
    await hold([{ symbol: 'ACME', quantity: 10, price: 10 }]);
    await refreshPrices(db, quote({ ACME: [['2025-12-31', 9], ['2026-01-05', 11], ['2026-01-06', 12]] }));
    expect(net()).toBe(12000);
    expect(new Valuer(db).totals('2026-01-05').net).toBe(11000);
  });
  it('asks for coins and funds separately, and refuses a price that can’t be the same thing', async () => {
    await hold([{ symbol: 'BTC', quantity: 1, price: 20 }], 'retirement');
    await hold([{ symbol: 'BTC', quantity: 1, price: 50000 }], 'crypto');
    const r = await refreshPrices(db, quote({ BTC: [['2026-01-02', 900]], 'BTC-USD': [['2026-01-02', 50000], ['2026-01-03', 51000]] }));
    expect(r.updated).toBe(1);
    expect(r.failed[0]).toMatchObject({ key: 'S:BTC' });
    expect(net()).toBe(5102000);
  });
  it('moves a fund with no ticker along with an index', async () => {
    await hold([{ symbol: '', name: 'US Market Trust', quantity: 10, price: 100 }], 'retirement');
    await call('PUT', '/api/securities', { key: 'N:US MARKET TRUST', proxy: { symbol: 'VTI', nav: 100, date: '2026-01-02' } });
    await refreshPrices(db, quote({ VTI: [['2026-01-02', 200], ['2026-01-05', 220]] }));
    expect(net()).toBe(110000);
  });
  it('keeps the last price when the service fails', async () => {
    await hold([{ symbol: 'ACME', quantity: 10, price: 10 }]);
    expect((await refreshPrices(db, quote({}))).failed).toHaveLength(1);
    expect((await refreshPrices(db, quote({ ACME: [['2026-01-05', 11]] }, 'CAD'))).failed[0].reason).toContain('CAD');
    expect(net()).toBe(10000);
  });
  it('parses the chart response', () => {
    const t = Date.parse('2026-01-05T14:30:00Z') / 1000;
    expect(parseChart({ chart: { result: [{ meta: { currency: 'USD', gmtoffset: -18000, regularMarketPrice: 12, regularMarketTime: t + 86400 }, timestamp: [t, t + 86400], indicators: { quote: [{ close: [11, null] }] } }] } }).closes)
      .toEqual([{ date: '2026-01-05', price: 11 }, { date: '2026-01-06', price: 12 }]);
    expect(() => parseChart({ chart: { result: null, error: { description: 'No data found' } } }, 404)).toThrow('No data found');
  });
});

it('uploads, previews and commits over HTTP', async () => {
  const f = new FormData();
  f.append('file', new Blob(['Date,Description,Amount\n2026-01-01,Shop,-5\n']), 'My Checking.csv');
  const res = new Response(f);
  const r = await app.inject({ method: 'POST', url: '/api/imports', headers: { ...auth, 'content-type': res.headers.get('content-type')! }, payload: Buffer.from(await res.arrayBuffer()) });
  expect(r.statusCode).toBe(200);
  const p = r.json();
  expect((await call('POST', `/api/imports/${p.id}/commit`, { accounts: { 'My Checking': { create: { name: 'Main', kind: 'checking' } } } })).body).toEqual({ transactions: 1, positions: 0, balances: 0 });
  expect((await call('GET', '/api/imports')).body[0]).toMatchObject({ filename: 'My Checking.csv', status: 'done' });
  expect((await call('POST', `/api/imports/${p.id}/undo`, {})).code).toBe(200);
});

it('offers the last holdings again after a newer balance has replaced them', async () => {
  const { id } = (await call('POST', '/api/accounts', { name: 'Late', kind: 'brokerage' })).body, account = async () => (await call('GET', `/api/accounts/${id}`)).body;
  await call('PUT', `/api/accounts/${id}/positions`, { date: '2026-01-05', positions: [{ symbol: 'ACME', quantity: 3, price: 10 }] });
  expect(await account()).toMatchObject({ cents: 3000, lastPositions: null });
  await call('POST', `/api/accounts/${id}/balances`, { cents: 9900, date: '2026-01-06' });
  expect(await account()).toMatchObject({ cents: 9900, positions: null, lastPositions: { date: '2026-01-05', rows: [{ symbol: 'ACME', quantity: 3, current: 10 }] } });
});
it('compresses long answers for clients that take it', async () => {
  for (let i = 0; i < 20; i++) await call('POST', '/api/accounts', { name: `Account ${i}`, kind: 'checking', cents: 100 });
  const get = (h: object) => app.inject({ url: '/api/plan', headers: { ...auth, ...h } });
  const plain = await get({}), small = await get({ 'accept-encoding': 'gzip, deflate' });
  expect(plain.headers['content-encoding']).toBeUndefined();
  expect(small.headers['content-encoding']).toBe('gzip');
  expect(gunzipSync(small.rawPayload).toString()).toBe(plain.body);
});

it('keeps the old prices and splits until a new source has answered', async () => {
  const { id } = (await call('POST', '/api/accounts', { name: 'Broker', kind: 'brokerage' })).body;
  await call('PUT', `/api/accounts/${id}/positions`, { date: '2026-01-05', positions: [{ symbol: 'ACME', quantity: 10, price: 90 }] });
  const split = { date: '2026-01-10', ratio: 3 }, value = () => new Valuer(db).totals(today()).net;
  await refreshPrices(db, async () => ({ currency: 'USD', splits: [split], closes: [{ date: '2026-01-05', price: 30 }, { date: '2026-01-12', price: 40 }] }));
  expect(value()).toBe(120000);
  await call('PUT', '/api/securities', { key: 'S:ACME', quoteSymbol: 'ACME.X' });
  await refreshPrices(db, quote({}));
  expect(value()).toBe(120000);
  await refreshPrices(db, quote({ 'ACME.X': [['2026-01-07', 50]] }));
  expect(value()).toBe(50000);
  expect(db.prepare("SELECT count(*) n FROM prices WHERE source = 'old-quote'").get()).toEqual({ n: 0 });
});
it('keeps the chosen color', async () => {
  expect((await call('GET', '/api/settings')).body.color).toBe('blue');
  expect((await call('PUT', '/api/settings', { color: 'teal' })).code).toBe(200);
  expect((await call('PUT', '/api/settings', { color: 'mauve' })).code).toBe(400);
  await call('PUT', '/api/settings', { quotes: false });
  expect((await call('GET', '/api/settings')).body.color).toBe('teal');
});
it('fetches again when a source changes during a refresh', async () => {
  const { id } = (await call('POST', '/api/accounts', { name: 'Broker', kind: 'brokerage' })).body;
  await call('PUT', `/api/accounts/${id}/positions`, { date: '2026-01-05', positions: [{ symbol: 'ACME', quantity: 1, price: 10 }] });
  let release = () => {};
  const asked: string[] = [], slow = buildApp({ db, quotes: async (s) => { asked.push(s); if (s === 'ACME') await new Promise<void>((r) => { release = r; }); return { currency: 'USD', closes: [{ date: '2026-01-06', price: s === 'ACME' ? 11 : 99 }] }; } });
  const go = (method: any, url: string, payload: any) => slow.inject({ method, url, payload, headers: auth });
  await go('PUT', '/api/settings', { quotes: true });
  const first = go('POST', '/api/prices/refresh', {}).then((r) => r.statusCode);
  while (!asked.length) await new Promise((r) => setTimeout(r, 1));
  await go('PUT', '/api/securities', { key: 'S:ACME', quoteSymbol: 'OTHER' });
  release();
  expect(await first).toBe(200);
  expect(asked).toEqual(['ACME', 'OTHER']);
  expect(new Valuer(db).totals(today()).net).toBe(9900);
});

describe('correcting a balance', () => {
  it('changes the amount and the day, and counts as the last one entered', async () => {
    const { id } = (await call('POST', '/api/accounts', { name: 'To correct', kind: 'savings', cents: 100, date: '2026-01-31' })).body;
    await call('POST', `/api/accounts/${id}/balances`, { cents: 200, date: '2026-02-28' });
    const list = async () => (await call('GET', `/api/accounts/${id}`)).body.balances;
    const [feb, jan] = await list();
    expect((await call('PUT', `/api/balances/${jan.id}`, { cents: 300, date: '2026-02-28' })).code).toBe(200);
    expect((await list()).map((b: any) => [b.date, b.cents])).toEqual([['2026-02-28', 300], ['2026-02-28', 200]]);
    expect((await call('GET', `/api/accounts/${id}`)).body.cents).toBe(300);
    expect((await call('PUT', `/api/balances/${feb.id}`, { cents: 1, date: '2999-01-01' })).code).toBe(400);
    expect((await call('PUT', `/api/balances/${jan.id}`, { cents: 1, date: '2026-01-31' })).code).toBe(404);
    expect(await list()).toHaveLength(2);
  });
});

describe('editing from the holdings page', () => {
  const make = async (name: string, positions?: any[]) => {
    const { id } = (await call('POST', '/api/accounts', { name, kind: 'brokerage' })).body;
    if (positions) await call('PUT', `/api/accounts/${id}/positions`, { positions, date: '2026-01-05' });
    return id as number;
  };
  const holdings = async () => (await call('GET', '/api/holdings')).body;
  const rows = async (id: number) => (await call('GET', `/api/accounts/${id}`)).body.positions?.map((p: any) => [p.symbol || p.name, p.quantity, p.cost_cents]);

  it('changes one holding across accounts and leaves the rest alone', async () => {
    const a = await make('A', [{ symbol: 'ACME', quantity: 10, price: 5 }, { symbol: 'ZED', quantity: 2, price: 7 }]), b = await make('B', [{ symbol: 'ACME', quantity: 4 }]);
    db.prepare('UPDATE positions SET cost_cents = 900').run();
    expect((await call('PUT', '/api/holdings', { key: 'S:ACME', accounts: [{ id: a, quantity: 12.5 }, { id: b, quantity: 0 }] })).code).toBe(200);
    expect(await rows(a)).toEqual([['ACME', 12.5, null], ['ZED', 2, 900]]);
    expect(await rows(b)).toEqual([]);
    const v = new Valuer(db);
    expect([v.value(v.accounts[0], '2026-01-06'), v.value(v.accounts[0], today())]).toEqual([6400, 7650]);
  });
  it('saves all accounts or none', async () => {
    const a = await make('A', [{ symbol: 'ACME', quantity: 10, price: 5 }]), b = await make('B', [{ symbol: 'ZED', quantity: 1, price: 1 }]);
    expect((await call('PUT', '/api/holdings', { key: 'S:ACME', accounts: [{ id: a, quantity: 1 }, { id: b, quantity: 1 }] })).code).toBe(409);
    expect(await rows(a)).toEqual([['ACME', 10, null]]);
  });
  it('merges lots into the new amount, and keeps them when it is the same', async () => {
    const a = await make('A', [{ symbol: 'ACME', quantity: 1, price: 5 }, { symbol: 'ZED', quantity: 1, price: 1 }, { symbol: 'ACME', quantity: 2 }]);
    await call('PUT', '/api/holdings', { key: 'S:ACME', accounts: [{ id: a, quantity: 3 }] });
    expect(await rows(a)).toHaveLength(3);
    await call('PUT', '/api/holdings', { key: 'S:ACME', accounts: [{ id: a, quantity: 5 }] });
    expect(await rows(a)).toEqual([['ACME', 5, null], ['ZED', 1, null]]);
  });
  it('adds a holding, but never in place of a whole balance', async () => {
    const a = await make('A', [{ symbol: 'ACME', quantity: 10, price: 5 }]), empty = await make('Empty');
    const { id: total } = (await call('POST', '/api/accounts', { name: 'Total only', kind: 'retirement', cents: 500000 })).body;
    expect(await holdings()).toMatchObject({ addTo: [{ id: a }, { id: empty }], accounts: [{ id: total, count: null }, { id: a, kind: 'brokerage', count: 1 }] });
    const add = (account: number, more: object) => call('POST', '/api/holdings', { account, symbol: '', quantity: 3, ...more });
    expect((await add(total, { symbol: 'ACME' })).code).toBe(409);
    expect((await add(a, { symbol: 'acme' })).code).toBe(409);
    expect((await add(a, {})).code).toBe(400);
    expect((await add(a, { symbol: 'NEW' })).body.error).toMatch(/Enter a price/);
    expect((await add(a, { symbol: 'NEW', price: 20 })).code).toBe(200);
    expect((await add(empty, { name: 'Cash' })).code).toBe(200);
    expect((await holdings()).holdings.map((h: any) => [h.key, h.cents])).toEqual([['S:NEW', 6000], ['S:ACME', 5000], ['CASH', 300]]);
  });
});
