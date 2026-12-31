// A home that follows an area's house price index. All places and numbers are made up.
import { beforeEach, expect, it } from 'vitest';
import { buildApp } from '../src/app.js';
import { openDb, type Db } from '../src/db.js';
import { levelOn, parseHouse, type HouseArea } from '../src/house.js';
import { today } from '../src/import/values.js';
import { Valuer } from '../src/valuation.js';

const FILE = '"Springfield, ZZ",10001,2019,4,-,-\n"Springfield, ZZ",10001,2020,1,100.00,( 1.20)\n"Springfield, ZZ",10001,2020,2,110.00,( 1.10)\n"Springfield, ZZ",10001,2020,3,121.00,( 1.00)\n"Shelbyville, ZZ  (MSAD)",10002,2020,3,200.00,( 1.00)\n';
let db: Db, app: ReturnType<typeof buildApp>, headers: Record<string, string>, id: number, calls: number, answer: () => HouseArea[];
const call = async (method: any, url: string, payload?: any) => (await app.inject({ method, url, payload, headers })).json();
const worth = (d: string) => { const v = new Valuer(db); return v.value(v.accounts[0], d)! / 100; };
const due = () => (app as any).refreshHouseIfDue();
beforeEach(async () => {
  db = openDb(':memory:'); calls = 0; answer = () => parseHouse(FILE);
  app = buildApp({ db, houses: async () => { calls++; return answer(); } });
  headers = { authorization: `Bearer ${(await app.inject({ method: 'POST', url: '/api/setup', payload: { password: 'long enough' } })).json().token}` };
  id = (await call('POST', '/api/accounts', { name: 'House', kind: 'property', cents: 20000000, date: '2020-02-15' })).id;
});
const follow = async () => { await call('POST', '/api/house-areas/refresh', {}); return call('PUT', `/api/accounts/${id}/area`, { area: '10001' }); };

it('reads the file and skips quarters without a level', () => {
  expect(parseHouse(FILE)).toEqual([
    { code: '10001', name: 'Springfield, ZZ', points: [[8080, 100], [8081, 110], [8082, 121]] },
    { code: '10002', name: 'Shelbyville, ZZ  (MSAD)', points: [[8082, 200]] },
  ]);
  expect(parseHouse('<!doctype html><p>Sorry, no</p>')).toEqual([]);
});

it('draws a straight line between quarters and stays put outside them', () => {
  const p = parseHouse(FILE)[0].points;
  expect([levelOn(p, '2019-01-01'), levelOn(p, '2020-02-15'), levelOn(p, '2020-03-31'), levelOn(p, '2020-05-15'), levelOn(p, '2030-01-01')]).toEqual([100, 100, 105, 110, 121]);
});

it('moves an entered value with the index, and starts over from a newer one', async () => {
  expect(worth('2021-01-01')).toBe(200000);
  await follow();
  expect([worth('2020-02-15'), worth('2020-05-15'), worth('2021-01-01')]).toEqual([200000, 220000, 242000]);
  await call('POST', `/api/accounts/${id}/balances`, { cents: 30000000, date: '2020-05-15' });
  expect([worth('2020-02-15'), worth('2020-05-15'), worth('2021-01-01')]).toEqual([200000, 300000, 330000]);
  await call('PUT', `/api/accounts/${id}/area`, { area: null });
  expect(worth('2021-01-01')).toBe(300000);
});

it('holds a value entered after the newest quarter until a later one is out', async () => {
  await follow();
  await call('POST', `/api/accounts/${id}/balances`, { cents: 30000000, date: '2020-11-15' });
  expect(worth('2021-06-01')).toBe(300000);
  answer = () => parseHouse(`${FILE}"Springfield, ZZ",10001,2020,4,130,-\n`);
  await call('POST', '/api/house-areas/refresh', {});
  expect(worth('2021-06-01')).toBe(300000);
  answer = () => parseHouse(`${FILE}"Springfield, ZZ",10001,2020,4,130,-\n"Springfield, ZZ",10001,2021,1,143,-\n`);
  await call('POST', '/api/house-areas/refresh', {});
  expect(worth('2021-06-01')).toBe(330000);
});

it('shows what it follows, counts as up to date, and draws the quarters in the history', async () => {
  await follow();
  const a = await call('GET', `/api/accounts/${id}`), o = await call('GET', '/api/overview');
  expect(a).toMatchObject({ cents: 24200000, asOf: today(), follows: { code: '10001', name: 'Springfield, ZZ', through: 'Q3 2020', error: null } });
  expect(o.net).toBe(24200000);
  expect(o.series.map((s: any) => s.date)).toEqual(['2020-02-15', '2020-05-15', '2020-08-15', today()]);
});

it('keeps the last figures when a download fails, is cut short or loses the area', async () => {
  await follow();
  answer = () => { throw new Error('fhfa.gov answered 503'); };
  expect((await call('POST', '/api/house-areas/refresh', {})).error).toContain('503');
  expect((await call('GET', `/api/accounts/${id}`)).follows.error).toContain('503');
  for (const text of ['<html>', FILE.split('\n').slice(0, 3).join('\n'), FILE.split('\n').slice(4).join('\n')]) {
    answer = () => parseHouse(text);
    await call('POST', '/api/house-areas/refresh', {});
    expect(worth('2021-01-01')).toBe(242000);
  }
});

it('downloads only while a home follows an area, and then once a week', async () => {
  await due();
  expect(calls).toBe(0);
  await follow(); await due();
  expect(calls).toBe(1);
  db.prepare("UPDATE settings SET value = json_set(value, '$.checked', '2020-01-01') WHERE key = 'housePrices'").run();
  await due();
  expect(calls).toBe(2);
  await call('PATCH', `/api/accounts/${id}`, { closed: true });
  db.prepare("UPDATE settings SET value = json_set(value, '$.checked', '2020-01-01') WHERE key = 'housePrices'").run();
  await due();
  expect(calls).toBe(2);
});

it('only lets a home follow a known area, and ignores it once the account is something else', async () => {
  await follow();
  expect((await call('PUT', `/api/accounts/${id}/area`, { area: '99999' })).error).toContain('from the list');
  await call('PATCH', `/api/accounts/${id}`, { kind: 'vehicle' });
  expect(worth('2021-01-01')).toBe(200000);
  expect((await call('PUT', `/api/accounts/${id}/area`, { area: '10001' })).error).toContain('Only a home');
});
