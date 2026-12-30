import { beforeEach, describe, expect, it } from 'vitest';
import { buildApp } from '../src/app.js';
import { openDb } from '../src/db.js';
import { today } from '../src/import/values.js';
import { defaultPlan, project } from '../src/projection.js';
import { blankRetirement, needed, retire, savings, type Facts, type Retirement } from '../src/retirement.js';

const facts = (f: Partial<Facts> = {}): Facts => ({ date: '2025-12-31', birthYear: 1985, investments: 10_000_00, open: 6_000_00, mortgage: 0, ...f });
const own = (r: Partial<Retirement>): Retirement => ({ ...blankRetirement, tax: 0.2, withdrawal: 0.05, inflation: 0, growth: 0, laterGrowth: 0, partialAge: 45, fullAge: 45, ...r });

describe('retirement', () => {
  it('turns monthly spending into a goal', () => {
    const n = needed(own({ loanPayment: 1000_00, housing: 500_00, spend: 2000_00, setAside: 500_00, fixed: 10_000_00, kids: 50_000_00 }), facts());
    expect(n).toMatchObject({ annual: 48_000_00, gross: 60_000_00, pot: 1_200_000_00, basic: 1_210_000_00, full: 1_260_000_00 });
  });
  it('counts health insurance only until 65', () => {
    expect(needed(own({ health: 100_00, fullAge: 60 }), facts()).health).toBe(7_500_00);
    expect(needed(own({ health: 100_00, fullAge: 70 }), facts()).health).toBe(0);
  });
  it('swaps the loan payment for what is owed', () => {
    const r = { loanPayment: 1000_00, spend: 1000_00, payoff: true };
    expect(needed(own(r), facts({ mortgage: 90_000_00 }))).toMatchObject({ annual: 12_000_00, owed: 90_000_00, basic: 390_000_00 });
    expect(needed(own({ ...r, owed: 20_000_00 }), facts({ mortgage: 90_000_00 })).owed).toBe(20_000_00);
  });
  it('takes inflation out of growth by dividing, and adds savings at the end of each year', () => {
    const p = savings(own({ growth: 0.21, inflation: 0.1, saving: 1_000_00 }), facts());
    expect(p.slice(0, 3).map((x) => [x.date, x.age, Math.round(x.cents)])).toEqual([['2025-12-31', 40, 10_000_00], ['2026-12-31', 41, 12_000_00], ['2027-12-31', 42, 14_200_00]]);
    expect(p.at(-1)!.age).toBe(100);
  });
  it('counts only what is left of the current year', () => {
    const p = savings(own({ saving: 365_00 }), facts({ date: '2025-07-02' }));
    expect(p.slice(0, 3).map((x) => [x.date, Math.round(x.cents)])).toEqual([['2025-07-02', 10_000_00], ['2025-12-31', 10_182_00], ['2026-12-31', 10_547_00]]);
  });
  it('switches to the second phase between partial and full retirement', () => {
    const r = retire(own({ saving: 1_000_00, partialAge: 42, fullAge: 44, laterSaving: 100_00 }), facts());
    expect([r.atPartial, r.atFull]).toEqual([12_000_00, 12_200_00]);
  });
  it('says when each goal is reached and what is short at the target', () => {
    // 12 × $40 ÷ 0.8 ÷ 0.05 is $12,000, and kids make it $17,000.
    const r = retire(own({ spend: 40_00, kids: 5_000_00, saving: 1_000_00 }), facts());
    expect(r).toMatchObject({ basicAge: 42, fullAge: 47, atFull: 15_000_00, surplusBasic: 3_000_00, surplusFull: -2_000_00 });
    expect(r.rates.map((x) => x.growth)).toEqual([0.15, 0.1, 0.07, 0]);
    expect(r.rates.at(-1)).toMatchObject({ cents: 15_000_00, basic: 42, full: 47 });
    expect(retire(own({ spend: 1_000_00 }), facts()).fullAge).toBeNull();
  });
  it('copes with a target age that has passed', () => {
    expect(retire(own({ partialAge: 30, fullAge: 35, saving: 1_000_00 }), facts())).toMatchObject({ target: 40, atPartial: 10_000_00, atFull: 10_000_00 });
  });
  it('puts a plan in the same money', () => {
    const rows = project({ date: '2025-12-31', accounts: [{ id: 1, kind: 'brokerage', cents: 10_000_00, holdings: [] }] }, { ...defaultPlan(2025), endYear: 2027, inflation: 0, accounts: { 1: { growth: 0.1 } } });
    const r = retire(own({ inflation: 0.1, spend: 33_00 }), facts(), [], { name: 'Mine', rows });
    expect(r.plan).toMatchObject({ lastAge: 42, cents: null, basic: 40, points: [{ cents: 10_000_00 }, { cents: 10_000_00 }, { cents: 10_000_00 }] });
  });
  it('gives a plan’s balance in whole cents', () => {
    const rows = project({ date: '2025-12-31', accounts: [{ id: 1, kind: 'brokerage', cents: 10_000_01, holdings: [] }] }, { ...defaultPlan(2025), endYear: 2032, inflation: 0, accounts: { 1: { growth: 0.07 } } });
    expect(Number.isInteger(retire(own({ inflation: 0.03 }), facts(), [], { name: 'Mine', rows }).plan!.cents)).toBe(true);
  });
  it('checks the years before 59½ against money outside retirement accounts', () => {
    const r = retire(own({ spend: 80_00, fixed: 100_00 }), facts());
    expect(r.bridge).toEqual({ years: 14.5, need: 17_500_00, have: 6_000_00 });
    expect(retire(own({ partialAge: 60, fullAge: 60 }), facts()).bridge.years).toBe(0);
  });
  it('adds up pay, with bonus deferrals taken from the bonus only', () => {
    const pay = { goal: 0.2, salary: 100_000_00, bonus: 0.1, plan: 0.1, planBonus: 0.5, hsa: 1_000_00, ira: 2_000_00, other: 3_000_00 };
    expect(retire(own({ pay }), facts()).pay).toMatchObject({ income: 110_000_00, goal: 22_000_00, planPay: 10_000_00, planBonus: 5_000_00, plan: 15_000_00, saved: 21_000_00 });
  });
});

describe('the retirement page', () => {
  let app: ReturnType<typeof buildApp>, auth: Record<string, string>;
  const y = +today().slice(0, 4);
  const call = async (method: string, url: string, payload?: any) => { const r = await app.inject({ method: method as any, url, payload, headers: auth }); return { code: r.statusCode, body: r.json() }; };
  beforeEach(async () => {
    app = buildApp({ db: openDb(':memory:') });
    auth = { authorization: `Bearer ${(await app.inject({ method: 'POST', url: '/api/setup', payload: { password: 'long enough' } })).json().token}` };
    for (const [name, kind, cents] of [['Broker', 'brokerage', 5_000_00], ['401(k)', 'retirement', 3_000_00], ['Bank', 'checking', 900_00], ['Home loan', 'mortgage', -70_000_00]] as const) {
      const { body } = await call('POST', '/api/accounts', { name, kind });
      await call('POST', `/api/accounts/${body.id}/balances`, { cents });
    }
  });

  it('needs a birth year, then reads investments and the mortgage from the balances', async () => {
    expect((await call('GET', '/api/retirement')).body).toMatchObject({ birthYear: null, result: null, started: false, input: blankRetirement });
    await call('PUT', '/api/settings', { birthYear: y - 40 });
    expect((await call('GET', '/api/retirement')).body).toMatchObject({ investments: 8_000_00, open: 5_000_00, mortgage: 70_000_00, result: { age: 40, plan: null } });
  });
  it('tries changes without keeping them, and keeps them when saved', async () => {
    await call('PUT', '/api/settings', { birthYear: y - 40 });
    const input = { ...blankRetirement, saving: 1_234_00, spend: 100_00 };
    expect((await call('POST', '/api/retirement/try', { input })).body.result.need.annual).toBe(1_200_00);
    expect((await call('GET', '/api/retirement')).body.started).toBe(false);
    expect((await call('PUT', '/api/retirement', { input })).code).toBe(200);
    expect((await call('GET', '/api/retirement')).body).toMatchObject({ started: true, input });
    expect((await call('GET', '/api/retirement/export')).body).toEqual({ retirement: input });
  });
  it('refuses figures that make no sense', async () => {
    for (const bad of [{ withdrawal: 0 }, { tax: 1 }, { saving: -1 }, { partialAge: 60, fullAge: 50 }]) expect((await call('PUT', '/api/retirement', { input: { ...blankRetirement, ...bad } })).code).toBe(400);
    expect((await call('PUT', '/api/retirement', { input: { spend: 1 } })).code).toBe(400);
  });
  it('compares with the tracked plan unless another is picked', async () => {
    await call('PUT', '/api/settings', { birthYear: y - 40 });
    const ids = [];
    for (const name of ['One', 'Two']) ids.push((await call('POST', '/api/plans', { name, plan: defaultPlan(y) })).body.id);
    const name = async (q = '') => (await call('GET', `/api/retirement${q}`)).body.result.plan?.name;
    expect(await name()).toBe('One');
    await call('PUT', '/api/plan/track', { scenarioId: ids[1] });
    expect(await name()).toBe('Two');
    expect(await name(`?planId=${ids[0]}`)).toBe('One');
    expect(await name('?planId=0')).toBeUndefined();
    expect(await name('?planId=999')).toBe('Two');
  });
});
