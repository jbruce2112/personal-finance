import { beforeEach, describe, expect, it } from 'vitest';
import { buildApp } from '../src/app.js';
import { openDb } from '../src/db.js';
import { today } from '../src/import/values.js';

describe('projects', () => {
  let app: ReturnType<typeof buildApp>, auth: Record<string, string>, blank: any;
  const next = +today().slice(0, 4) + 1;
  const call = async (method: any, url: string, payload?: any) => { const r = await app.inject({ method, url, payload, headers: auth }); return { code: r.statusCode, body: r.json() }; };
  const list = async () => (await call('GET', '/api/projects')).body.projects;
  const target = async () => (await call('GET', '/api/cash')).body.years.find((y: any) => y.year === next).target;
  const saveFor = (t: any) => call('PUT', '/api/cash/settings', { years: { [next]: { main: 'Fund', side: null, target: t } } });
  const deck = { name: 'New deck', cents: 0, items: [{ name: 'Boards', cents: 200000 }, { name: 'Labor', cents: 150000, done: true }, { name: 'Discount', cents: -10000 }] };
  beforeEach(async () => {
    app = buildApp({ db: openDb(':memory:') });
    auth = { authorization: `Bearer ${(await app.inject({ method: 'POST', url: '/api/setup', payload: { password: 'long enough' } })).json().token}` };
    await call('PUT', '/api/cash/settings', { start: { date: `${next - 1}-01-01`, cents: 1000000 } });
    blank = (await call('GET', '/api/plan')).body.blank;
  });
  it('cost what their lines add up to', async () => {
    const { id } = (await call('POST', '/api/cash/projects', deck)).body;
    expect((await list())[0]).toMatchObject({ cents: 340000, done: false, items: [{ name: 'Boards', done: false }, { name: 'Labor', done: true }, { cents: -10000 }] });
    await call('PUT', `/api/cash/projects/${id}`, { ...deck, done: false, items: [deck.items[2], deck.items[0], deck.items[1]] });
    expect((await list())[0].items.map((i: any) => i.name)).toEqual(['Discount', 'Boards', 'Labor']);
    // Without lines in the request, the breakdown stays and still decides the cost.
    await call('PUT', `/api/cash/projects/${id}`, { name: 'Deck', cents: 5, done: false });
    expect((await list())[0]).toMatchObject({ name: 'Deck', cents: 340000 });
    await call('PUT', `/api/cash/projects/${id}`, { name: 'Deck', cents: 5, done: false, items: [] });
    expect((await list())[0]).toMatchObject({ cents: 5, items: [] });
    expect((await call('POST', '/api/cash/projects', { name: 'x', cents: 0, items: [{ name: 'Discount', cents: -1 }] })).code).toBe(400);
    expect(await list()).toHaveLength(1);
  });
  it('feed the savings target, until the balance has their cost', async () => {
    const { id } = (await call('POST', '/api/cash/projects', deck)).body;
    await saveFor({ name: 'old', cents: 1, projectId: id });
    expect(await target()).toEqual({ name: 'New deck', cents: 340000, projectId: id });
    expect((await list())[0].savingIn).toEqual([next]);
    await call('POST', '/api/cash/events', { date: `${next}-06-01`, kind: 'project', projectId: id });
    expect(await target()).toBeNull();
    await call('PUT', '/api/cash/settings', { years: { [next]: { main: 'Fund', side: null, target: { name: 'Gone', cents: 7, projectId: 99 } } } });
    expect(await target()).toEqual({ name: 'Gone', cents: 7 });
  });
  it('feed plans, which keep the last figures when the project is deleted', async () => {
    const { id } = (await call('POST', '/api/cash/projects', deck)).body;
    await saveFor({ name: 'New deck', cents: 0, projectId: id });
    await call('POST', '/api/plans', { name: 'Mine', plan: { ...blank, events: [{ year: next, label: 'old', cents: -1, projectId: id }, { year: next, label: 'Gift', cents: 50 }] } });
    const events = async () => (await call('GET', '/api/plan')).body.scenarios[0].plan.events;
    expect(await events()).toEqual([{ year: next, label: 'New deck', cents: -340000, projectId: id }, { year: next, label: 'Gift', cents: 50 }]);
    await call('PUT', `/api/cash/projects/${id}`, { name: 'Big deck', cents: 0, done: false, items: [{ name: 'All', cents: 400000 }] });
    expect((await events())[0]).toMatchObject({ label: 'Big deck', cents: -400000 });
    expect((await list())[0].plans).toEqual([{ name: 'Mine', year: next }]);
    await call('DELETE', `/api/cash/projects/${id}`);
    // SQLite hands the same id to the next project, which must not inherit the links.
    expect((await call('POST', '/api/cash/projects', { name: 'Shed', cents: 9 })).body.id).toBe(id);
    expect((await events())[0]).toEqual({ year: next, label: 'Big deck', cents: -400000 });
    expect(await target()).toEqual({ name: 'Big deck', cents: 400000 });
  });
  it('keep their lines and links through files', async () => {
    await call('POST', '/api/cash/projects', { name: 'Shed', cents: 9 });
    const { id } = (await call('POST', '/api/cash/projects', deck)).body;
    await saveFor({ name: 'New deck', cents: 0, projectId: id });
    await call('POST', '/api/plans', { name: 'Mine', plan: { ...blank, events: [{ year: next, label: '', cents: 0, projectId: id }] } });
    const cash = (await call('GET', '/api/cash/export')).body, plans = (await call('GET', '/api/plans/export')).body;
    expect(cash.cashPlan.years[next].target).toEqual({ name: 'New deck', cents: 340000, project: 1 });
    // The other way round, so the ids change.
    cash.cashPlan.projects.reverse();
    cash.cashPlan.years[next].target.project = 0;
    expect((await call('POST', '/api/cash/import', { ...cash, replace: true })).code).toBe(200);
    const p = (await list()).find((x: any) => x.name === 'New deck');
    expect(p).toMatchObject({ cents: 340000, savingIn: [next], plans: [{ name: 'Mine', year: next }] });
    expect(p.items).toHaveLength(3);
    expect((await call('POST', '/api/plans/import', plans)).code).toBe(200);
    expect((await call('GET', '/api/plan')).body.scenarios.map((s: any) => s.plan.events[0].projectId)).toEqual([p.id, p.id]);
  });
});
