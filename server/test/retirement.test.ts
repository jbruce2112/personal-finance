import { beforeEach, describe, expect, it } from 'vitest';
import { buildApp } from '../src/app.js';
import { addMonths } from '../src/cash.js';
import { openDb, setSetting, type Db } from '../src/db.js';
import { today } from '../src/import/values.js';
import { blankRetirement, upgradeRetirement, type Retirement } from '../src/figures.js';
import { defaultPlan } from '../src/projection.js';
import { needed, retire, savings, trackable, type Facts } from '../src/retirement.js';

const facts = (f: Partial<Facts> = {}): Facts => ({ date: '2025-12-31', birthYear: 1985, investments: 10_000_00, open: 6_000_00, mortgage: 0, ...f });
const own = (r: Partial<Retirement>): Retirement => ({ ...blankRetirement, tax: 0.2, withdrawal: 0.05, inflation: 0, growth: 0, age: 45, ...r });
const line = (cents: number, loan?: boolean) => ({ name: 'x', cents, ...(loan && { loan }) });
/** Figures as they were saved when there was a basic and a full goal. */
const old = { loanPayment: 1000_00, housing: 500_00, spend: 2000_00, setAside: 500_00, tax: 0.2, withdrawal: 0.05, fixed: 10_000_00, health: 100_00, kids: 50_000_00, payoff: false, owed: null, saving: 1_000_00, growth: 0.06, inflation: 0.02, partialAge: 55, laterSaving: 5_00, laterGrowth: 0.01, fullAge: 60, pay: blankRetirement.pay };

describe('retirement', () => {
  it('turns monthly spending into a goal', () => {
    const n = needed(own({ spend: [line(1000_00, true), line(3000_00)], costs: [line(10_000_00), line(50_000_00)] }), facts());
    expect(n).toMatchObject({ annual: 48_000_00, gross: 60_000_00, pot: 1_200_000_00, costs: 60_000_00, goal: 1_260_000_00 });
  });
  it('swaps the loan payment for what is owed', () => {
    const r = { spend: [line(1000_00, true), line(1000_00)], payoff: true };
    expect(needed(own(r), facts({ mortgage: 90_000_00 }))).toMatchObject({ annual: 12_000_00, owed: 90_000_00, goal: 390_000_00 });
    expect(needed(own({ ...r, owed: 20_000_00 }), facts({ mortgage: 90_000_00 })).owed).toBe(20_000_00);
  });
  it('keeps the full goal of figures saved with two goals', () => {
    const r = upgradeRetirement(old);
    // 12 × $4,000 ÷ 0.8 ÷ 0.05, the fixed cost, five years of insurance before tax, and kids.
    expect(needed(r, facts()).goal).toBe(1_200_000_00 + 10_000_00 + 7_500_00 + 50_000_00);
    expect(r).toMatchObject({ age: 60, saving: 1_000_00, growth: 0.06 });
    expect(r.spend[0]).toEqual({ name: 'House loan payment', cents: 1000_00, loan: true });
    expect(upgradeRetirement(r)).toBe(r);
    expect(upgradeRetirement({ ...old, health: 0, kids: 0, fixed: 0, setAside: 0 })).toMatchObject({ costs: [], spend: [{ loan: true }, {}, {}] });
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
  it('says when the goal is reached and what is short at the target', () => {
    // 12 × $40 ÷ 0.8 ÷ 0.05 is $12,000, and the cost makes it $17,000.
    const r = retire(own({ spend: [line(40_00)], costs: [line(5_000_00)], saving: 1_000_00 }), facts());
    expect(r).toMatchObject({ goalAge: 47, atTarget: 15_000_00, surplus: -2_000_00 });
    expect(r.rates.map((x) => x.growth)).toEqual([0.15, 0.1, 0.07, 0]);
    expect(r.rates.at(-1)).toMatchObject({ cents: 15_000_00, reached: 47 });
    expect(retire(own({ spend: [line(1_000_00)] }), facts()).goalAge).toBeNull();
  });
  it('copes with a target age that has passed', () => {
    expect(retire(own({ age: 35, saving: 1_000_00 }), facts())).toMatchObject({ target: 40, atTarget: 10_000_00 });
  });
  it('tracks a projection in the money of each date, up to the target age', () => {
    const p = trackable(own({ growth: 0.21, inflation: 0.1, saving: 1_000_00, age: 42 }), facts());
    // $12,000 and $14,200 in today's money, with one and two years of 10% inflation.
    expect(p).toEqual([{ date: '2025-12-31', cents: 10_000_00 }, { date: '2026-12-31', cents: 13_200_00 }, { date: '2027-12-31', cents: 17_182_00 }]);
    expect(trackable(own({ age: 40 }), facts())).toHaveLength(1);
  });
  it('checks the years before 59½ against money outside retirement accounts', () => {
    const r = retire(own({ spend: [line(80_00)], costs: [line(100_00)] }), facts());
    expect(r.bridge).toEqual({ years: 14.5, need: 17_500_00, have: 6_000_00 });
    expect(retire(own({ age: 60 }), facts()).bridge.years).toBe(0);
  });
  it('adds up pay, with bonus deferrals taken from the bonus only', () => {
    const pay = { goal: 0.2, salary: 100_000_00, bonus: 0.1, plan: 0.1, planBonus: 0.5, hsa: 1_000_00, ira: 2_000_00, other: 3_000_00 };
    expect(retire(own({ pay }), facts()).pay).toMatchObject({ income: 110_000_00, goal: 22_000_00, planPay: 10_000_00, planBonus: 5_000_00, plan: 15_000_00, saved: 21_000_00 });
  });
});

describe('the retirement page', () => {
  let db: Db, app: ReturnType<typeof buildApp>, auth: Record<string, string>;
  const y = +today().slice(0, 4);
  const call = async (method: string, url: string, payload?: any) => { const r = await app.inject({ method: method as any, url, payload, headers: auth }); return { code: r.statusCode, body: r.json() }; };
  beforeEach(async () => {
    db = openDb(':memory:');
    app = buildApp({ db });
    auth = { authorization: `Bearer ${(await app.inject({ method: 'POST', url: '/api/setup', payload: { password: 'long enough' } })).json().token}` };
    for (const [name, kind, cents] of [['Broker', 'brokerage', 5_000_00], ['401(k)', 'retirement', 3_000_00], ['Bank', 'checking', 900_00], ['Home loan', 'mortgage', -70_000_00]] as const) {
      const { body } = await call('POST', '/api/accounts', { name, kind });
      await call('POST', `/api/accounts/${body.id}/balances`, { cents });
    }
  });

  it('needs a birth year, then reads investments and the mortgage from the balances', async () => {
    expect((await call('GET', '/api/retirement')).body).toMatchObject({ birthYear: null, result: null, started: false, input: blankRetirement });
    await call('PUT', '/api/settings', { birthYear: y - 40 });
    expect((await call('GET', '/api/retirement')).body).toMatchObject({ investments: 8_000_00, open: 5_000_00, mortgage: 70_000_00, track: null, result: { age: 40 } });
  });
  it('tries changes without keeping them, and keeps them when saved', async () => {
    await call('PUT', '/api/settings', { birthYear: y - 40 });
    const input = { ...blankRetirement, saving: 1_234_00, spend: [line(100_00)] };
    expect((await call('POST', '/api/retirement/try', { input })).body.result.need.annual).toBe(1_200_00);
    expect((await call('GET', '/api/retirement')).body.started).toBe(false);
    expect((await call('PUT', '/api/retirement', { input })).code).toBe(200);
    expect((await call('GET', '/api/retirement')).body).toMatchObject({ started: true, input });
    expect((await call('GET', '/api/retirement/export')).body).toEqual({ retirement: input });
  });
  it('refuses figures that make no sense', async () => {
    for (const bad of [{ withdrawal: 0 }, { tax: 1 }, { saving: -1 }, { age: 12 }, { spend: 5 }]) expect((await call('PUT', '/api/retirement', { input: { ...blankRetirement, ...bad } })).code).toBe(400);
    expect((await call('PUT', '/api/retirement', { input: { spend: 1 } })).code).toBe(400);
  });
  it('still opens figures and files saved with two goals', async () => {
    await call('PUT', '/api/settings', { birthYear: y - 40 });
    setSetting(db, 'retirement', old);
    expect((await call('GET', '/api/retirement')).body).toMatchObject({ started: true, input: { age: 60, inflation: 0.02 }, result: { need: { goal: 1_267_500_00 } } });
    expect((await call('PUT', '/api/retirement', { input: { ...old, fullAge: 62 } })).code).toBe(200);
    expect((await call('GET', '/api/retirement')).body.input).toMatchObject({ age: 62, costs: [{}, {}, { name: 'Kids', cents: 50_000_00 }] });
    // What an iPhone app that hasn't been updated reads.
    const { input, result: r } = (await call('GET', '/api/retirement')).body;
    expect([input.partialAge, r.need.basic, r.need.full, r.surplusBasic, r.atFull, r.basicAge, r.fullAge, r.rates[0].full]).toEqual([62, r.need.goal, r.need.goal, r.surplus, r.atTarget, r.goalAge, r.goalAge, r.rates[0].reached]);
  });
  it('shares inflation and the withdrawal rate with every plan', async () => {
    const plans = async () => (await call('GET', '/api/plan')).body;
    await call('POST', '/api/plans', { name: 'One', plan: { ...defaultPlan(y), inflation: 0.05, withdrawal: 0.03 } });
    expect((await call('GET', '/api/retirement')).body.input).toMatchObject({ inflation: 0.05, withdrawal: 0.03 });
    await call('POST', '/api/plans', { name: 'Two', plan: defaultPlan(y) });
    expect((await plans()).scenarios.map((s: any) => s.plan.inflation)).toEqual([0.03, 0.03]);
    await call('PUT', '/api/retirement', { input: { ...blankRetirement, inflation: 0.01, withdrawal: 0.02 } });
    expect(await plans()).toMatchObject({ blank: { inflation: 0.01, withdrawal: 0.02 }, scenarios: [{ plan: { inflation: 0.01 } }, { plan: { withdrawal: 0.02 } }] });
    await call('PATCH', '/api/plans/1', { name: 'Renamed' });
    expect((await call('GET', '/api/retirement')).body.input.inflation).toBe(0.01);
  });
  it('lets a plan follow the retirement spending', async () => {
    expect((await call('GET', '/api/plan')).body.retirement).toBeNull();
    await call('PUT', '/api/settings', { birthYear: y - 40 });
    const input = { ...blankRetirement, age: 50, tax: 0.2, spend: [line(100_00), line(50_00, true)] };
    await call('PUT', '/api/retirement', { input });
    const { retirement: spending } = (await call('GET', '/api/plan')).body;
    // You retire at the end of the year you turn 50, so spending starts in the next.
    expect(spending).toEqual({ from: y + 11, yearly: 1_800_00, tax: 0.2, linked: true });
    await call('POST', '/api/plans', { name: 'One', plan: { ...defaultPlan(y), spending } });
    await call('PUT', '/api/retirement', { input: { ...input, age: 52, payoff: true } });
    const now = async () => (await call('GET', '/api/plan')).body.scenarios[0].plan.spending;
    expect(await now()).toEqual({ from: y + 13, yearly: 1_200_00, tax: 0.2, linked: true });
    await call('PUT', '/api/settings', { birthYear: null });
    expect(await now()).toEqual({ from: y + 11, yearly: 1_800_00, tax: 0.2 });
  });
  it('says how real balances compare with the tracked projection', async () => {
    const track = async () => (await call('GET', '/api/retirement')).body.track, put = (on: boolean) => call('PUT', '/api/retirement/track', { on });
    expect((await put(true)).code).toBe(409);
    await call('PUT', '/api/settings', { birthYear: y - 40 });
    const input = { ...blankRetirement, age: 60, saving: 1_000_00, growth: 0.1, inflation: 0 };
    await call('PUT', '/api/retirement', { input });
    expect((await put(true)).code).toBe(200);
    const before = await track();
    expect(before).toMatchObject({ date: today(), age: 60, growth: 0.1, expected: 8_000_00, newAccounts: 0, earlyUntil: addMonths(today(), 1), before: [], history: [{ cents: 8_000_00, expected: 8_000_00 }] });
    // Neither new figures nor a new balance move what was expected. A new bank account isn't an investment.
    await call('PUT', '/api/retirement', { input: { ...input, growth: 0.5 } });
    await call('POST', '/api/accounts/1/balances', { cents: 4_000_00 });
    await call('POST', '/api/accounts', { name: 'Second bank', kind: 'savings', cents: 5 });
    expect(await track()).toEqual({ ...before, history: [{ date: today(), cents: 7_000_00, expected: 8_000_00 }] });
    await call('POST', '/api/accounts', { name: 'IRA', kind: 'retirement', cents: 100 });
    expect((await track()).newAccounts).toBe(1);

    // As if tracking had begun two years ago, on the way from $6,000 to $10,000 a year from now.
    const on = (years: number) => `${y + years}${today().slice(4).replace('02-29', '02-28')}`, points = [{ date: on(-2), cents: 6_000_00 }, { date: on(-1), cents: 7_000_00 }, { date: on(1), cents: 10_000_00 }, { date: on(2), cents: 12_000_00 }];
    await call('POST', '/api/accounts/2/balances', { cents: 2_000_00, date: on(-2) });
    setSetting(db, 'retirementTrack', { date: on(-2), age: 60, growth: 0.1, saving: 0, inflation: 0, accounts: 3, points });
    // Three years before is further back than the chart goes, so it starts at two with the balance held then.
    await call('POST', '/api/accounts/2/balances', { cents: 1_000_00, date: addMonths(on(-2), -36) });
    await call('POST', '/api/accounts/2/balances', { cents: 1_500_00, date: addMonths(on(-2), -12) });
    const later = await track();
    expect(later.earlyUntil).toBeNull();
    expect(later.before).toEqual([{ date: addMonths(on(-2), -24), cents: 1_000_00 }, { date: addMonths(on(-2), -12), cents: 1_500_00 }]);
    expect(Math.abs(later.expected - 8_500_00)).toBeLessThan(5_00);
    expect(later.ahead).toEqual([points[2]]);
    expect(later.history[0]).toMatchObject({ date: on(-2), cents: 2_000_00, expected: 6_000_00 });
    // The projection has run out.
    setSetting(db, 'retirementTrack', { date: on(-2), age: 60, growth: 0.1, saving: 0, inflation: 0, accounts: 3, points: points.slice(0, 2) });
    expect(await track()).toMatchObject({ expected: null, ahead: [] });
    await put(false);
    expect(await track()).toBeNull();
  });
  it('gives the overview its goal, and leaves goals from the old Plan page alone', async () => {
    const goals = async () => (await call('GET', '/api/overview')).body.goals;
    await call('POST', '/api/goals', { name: 'Old', cents: 100000, basis: 'net' });
    expect(await goals()).toEqual([]);
    await call('PUT', '/api/retirement', { input: { ...blankRetirement, tax: 0.2, withdrawal: 0.05, spend: [line(1000_00)] } });
    expect(await goals()).toEqual([{ id: 0, name: 'Retirement', cents: 300_000_00, basis: 'investments', year: null, current: 8_000_00 }]);
    expect((await call('GET', '/api/plan')).body.goals).toMatchObject([{ name: 'Old' }]);
  });
});
