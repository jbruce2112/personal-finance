// The iPhone app's pages: tags, and many in one request. All numbers are made up.
import { gunzipSync } from 'node:zlib';
import { afterEach, beforeEach, expect, it, vi } from 'vitest';
import { buildApp } from '../src/app.js';
import { openDb, type Db } from '../src/db.js';

let db: Db, app: ReturnType<typeof buildApp>, headers: Record<string, string>, id: number;
const call = async (method: any, url: string, payload?: any) => (await app.inject({ method, url, payload, headers })).json();
const get = (path: string, more: Record<string, string> = {}) => app.inject({ url: `/api${path}`, headers: { ...headers, ...more } });
const batch = async (pages: { path: string; tag?: string }[]) => (await call('POST', '/api/pages', { pages })).pages as { path: string; tag?: string; body?: string; status?: number }[];
const balance = (cents: number) => call('POST', `/api/accounts/${id}/balances`, { date: '2030-04-01', cents });
const PAGES = () => [...['1m', '6m', 'ytd', '1y', '5y', 'all'].map((r) => `/overview?range=${r}`), '/retirement', '/cash', '/holdings', '/checkin', '/changes?by=month', '/changes?by=year', `/accounts/${id}`, `/accounts/${id}?range=5y`];
const signIn = async () => { headers = { authorization: `Bearer ${(await app.inject({ method: 'POST', url: '/api/setup', payload: { password: 'long enough' } })).json().token}` }; };

beforeEach(async () => {
  vi.useFakeTimers({ now: new Date('2030-04-20T12:00:00'), toFake: ['Date'] });
  db = openDb(':memory:'); app = buildApp({ db });
  await signIn();
  id = (await call('POST', '/api/accounts', { name: 'Bank', kind: 'checking', cents: 100000, date: '2030-01-31' })).id;
});
afterEach(() => { vi.useRealTimers(); });

it('tags a page and says when it hasn’t changed', async () => {
  for (const path of PAGES()) {
    const first = await get(path), tag = first.headers.etag as string;
    expect(first.statusCode, path).toBe(200);
    expect(tag, path).toMatch(/^"[\w-]{16,}"$/);
    expect(first.headers['cache-control']).toBe('no-store');
    const again = await get(path, { 'if-none-match': tag });
    expect([again.statusCode, again.body, again.headers.etag], path).toEqual([304, '', tag]);
    expect((await get(path, { 'if-none-match': '"something-else"' })).statusCode).toBe(200);
  }
});

it('tags the text before it’s compressed', async () => {
  const plain = await get('/overview?range=all'), zipped = await get('/overview?range=all', { 'accept-encoding': 'gzip' });
  expect(zipped.headers['content-encoding']).toBe('gzip');
  expect(zipped.headers.etag).toBe(plain.headers.etag);
});

it('gives no tag to errors, other requests, or a caller who isn’t signed in', async () => {
  for (const path of ['/accounts/999', '/settings', '/overview', '/changes?by=month&before=2030-01']) expect((await get(path)).headers.etag, path).toBeUndefined();
  const out = await app.inject({ url: '/api/overview?range=1y', headers: { 'if-none-match': (await get('/overview?range=1y')).headers.etag as string } });
  expect([out.statusCode, out.headers.etag]).toEqual([401, undefined]);
});

it('changes a tag when the figures change, and only then', async () => {
  const path = `/accounts/${id}`, first = (await get(path)).headers.etag;
  expect((await get(path)).headers.etag).toBe(first);
  await balance(123000);
  const second = (await get(path)).headers.etag;
  expect(second).not.toBe(first);
  expect((await get(path)).headers.etag).toBe(second);
});

it('answers many pages in order, each with the same text as on its own', async () => {
  const paths = PAGES().reverse(), pages = await batch(paths.map((path) => ({ path })));
  expect(pages.map((p) => p.path)).toEqual(paths);
  for (const p of pages) {
    const alone = await get(p.path);
    expect(Buffer.from(p.body!).equals(alone.rawPayload), p.path).toBe(true);
    expect(`"${p.tag}"`).toBe(alone.headers.etag);
  }
});

it('leaves out what the caller already has', async () => {
  const first = await batch(PAGES().map((path) => ({ path })));
  const same = await batch(first.map(({ path, tag }) => ({ path, tag })));
  expect(same).toEqual(first.map(({ path, tag }) => ({ path, tag })));
  await balance(123000);
  const after = await batch(first.map(({ path, tag }) => ({ path, tag })));
  const changed = after.filter((p) => p.body !== undefined).map((p) => p.path);
  expect(changed).toContain(`/accounts/${id}`);
  expect(changed).toContain('/overview?range=all');
  expect(changed).not.toContain('/holdings');
});

it('signs in by cookie too', async () => {
  const cookie = `pf_session=${headers.authorization.slice(7)}`;
  const r = await app.inject({ method: 'POST', url: '/api/pages', headers: { cookie }, payload: { pages: [{ path: '/cash' }] } });
  expect(r.json().pages[0].body).toBe((await get('/cash')).body);
});

it('refuses what isn’t a page, without fetching it', async () => {
  const seen: string[] = [];
  app = buildApp({ db: openDb(':memory:') });
  app.addHook('onRequest', async (req) => { seen.push(req.url); });
  await signIn();
  seen.length = 0;
  const not = ['/backup', '/settings', '/overview', '/overview?range=2y', '/overview?range=1y&x=1', '/accounts/1/../2', '/accounts/x', '//evil', '/cash\n', '/cash/export', 'cash', '/changes?by=month&before=2030-01'];
  expect(await batch(not.map((path) => ({ path })))).toEqual(not.map((path) => ({ path, status: 400 })));
  expect(seen).toEqual(['/api/pages']);
});

it('fails one page without failing the rest', async () => {
  const pages = await batch([{ path: '/cash' }, { path: '/accounts/999' }, { path: '/holdings' }]);
  expect(pages[1]).toEqual({ path: '/accounts/999', status: 404 });
  expect([pages[0].body, pages[2].body].every(Boolean)).toBe(true);
});

it('needs a sign-in, and takes at most 100 pages', async () => {
  const out = await app.inject({ method: 'POST', url: '/api/pages', payload: { pages: [{ path: '/cash' }] } });
  expect(out.statusCode).toBe(401);
  const many = (n: number) => app.inject({ method: 'POST', url: '/api/pages', headers, payload: { pages: Array.from({ length: n }, () => ({ path: '//x' })) } });
  expect((await many(100)).statusCode).toBe(200);
  expect((await many(101)).statusCode).toBe(400);
  for (const page of [{}, { path: 'x'.repeat(101) }, { path: '/cash', tag: 'x'.repeat(65) }]) expect((await app.inject({ method: 'POST', url: '/api/pages', headers, payload: { pages: [page] } })).statusCode).toBe(400);
});

it('compresses the whole answer', async () => {
  const r = await app.inject({ method: 'POST', url: '/api/pages', headers: { ...headers, 'accept-encoding': 'gzip' }, payload: { pages: PAGES().map((path) => ({ path })) } });
  expect(r.headers['content-encoding']).toBe('gzip');
  expect(JSON.parse(gunzipSync(r.rawPayload).toString()).pages).toHaveLength(PAGES().length);
});
